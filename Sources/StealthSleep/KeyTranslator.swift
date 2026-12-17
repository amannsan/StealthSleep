import Foundation
import Carbon
import CoreGraphics

enum KeyAction {
    case submit
    case backspace
    case clear
    case character(String)
    case ignore
}

/// Translates physical keyCodes directly to ASCII characters using the system's ASCII-capable layout,
/// completely bypassing Japanese/IME input modes so passwords work reliably in the dark.
final class KeyTranslator {
    static let shared = KeyTranslator()

    private let lock = NSLock()
    private var layoutData: Data?
    private var keyboardType: UInt32 = 0

    private init() {
        reloadLayoutOnMainThread()
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reloadLayoutOnMainThread()
        }
    }

    func reloadLayoutOnMainThread() {
        assert(Thread.isMainThread, "TIS API must be called on the main thread")
        let kbdType = UInt32(LMGetKbdType())
        var extracted: Data?
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let rawPtr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let cfData = Unmanaged<CFData>.fromOpaque(rawPtr).takeUnretainedValue()
            extracted = cfData as Data
        }
        lock.lock()
        self.keyboardType = kbdType
        if let data = extracted {
            self.layoutData = data
        }
        lock.unlock()
    }

    func translate(keyCode: UInt16, flags: CGEventFlags) -> KeyAction {
        // Return / Numpad Enter
        if keyCode == 36 || keyCode == 76 {
            return .submit
        }
        // Delete (Backspace)
        if keyCode == 51 {
            return .backspace
        }
        // Escape
        if keyCode == 53 {
            return .clear
        }
        // Ignore Command / Control shortcuts so accidental shortcuts never pollute the password buffer
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            return .ignore
        }

        lock.lock()
        let data = self.layoutData
        let kbdType = self.keyboardType
        lock.unlock()

        guard let data else { return .ignore }

        var modifierKeyState: UInt32 = 0
        if flags.contains(.maskShift) {
            modifierKeyState |= UInt32(shiftKey >> 8) & 0xFF
        }
        if flags.contains(.maskAlphaShift) {
            modifierKeyState |= UInt32(alphaLock >> 8) & 0xFF
        }
        if flags.contains(.maskAlternate) {
            modifierKeyState |= UInt32(optionKey >> 8) & 0xFF
        }

        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 8)
        var actualLength: Int = 0

        let status: OSStatus = data.withUnsafeBytes { rawBuffer in
            guard let ptr = rawBuffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return -1
            }
            return UCKeyTranslate(
                ptr,
                keyCode,
                UInt16(kUCKeyActionDown),
                modifierKeyState,
                kbdType,
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                chars.count,
                &actualLength,
                &chars
            )
        }

        guard status == noErr, actualLength > 0 else { return .ignore }

        let str = String(utf16CodeUnits: chars, count: actualLength)
        // Filter out non-printable control characters
        let printable = str.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F }
        let cleaned = String(String.UnicodeScalarView(printable))
        return cleaned.isEmpty ? .ignore : .character(cleaned)
    }
}
