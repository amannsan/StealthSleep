import AppKit
import Carbon
import Foundation

struct ShortcutConfig: Equatable {
    var enabled: Bool
    var keyCode: UInt32
    var carbonModifiers: UInt32

    /// Simple, easy-to-press default that rarely conflicts with macOS system shortcuts: Control + Option + L
    static let defaultConfig = ShortcutConfig(
        enabled: true,
        keyCode: UInt32(kVK_ANSI_L),
        carbonModifiers: UInt32(controlKey | optionKey)
    )

    private static let enabledKey = "StealthSleep.shortcut.enabled"
    private static let keyCodeKey = "StealthSleep.shortcut.keyCode"
    private static let modifiersKey = "StealthSleep.shortcut.carbonModifiers"

    static func load() -> ShortcutConfig {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: keyCodeKey) != nil else {
            return .defaultConfig
        }
        return ShortcutConfig(
            enabled: defaults.bool(forKey: enabledKey),
            keyCode: UInt32(defaults.integer(forKey: keyCodeKey)),
            carbonModifiers: UInt32(defaults.integer(forKey: modifiersKey))
        )
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(enabled, forKey: Self.enabledKey)
        defaults.set(Int(keyCode), forKey: Self.keyCodeKey)
        defaults.set(Int(carbonModifiers), forKey: Self.modifiersKey)
    }

    var displayString: String {
        guard enabled else {
            return L10n.text(en: "Disabled", ja: "無効")
        }
        var s = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { s += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { s += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { s += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { s += "⌘" }
        s += Self.keyName(for: keyCode)
        return s
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mod: UInt32 = 0
        if flags.contains(.control) { mod |= UInt32(controlKey) }
        if flags.contains(.option) { mod |= UInt32(optionKey) }
        if flags.contains(.shift) { mod |= UInt32(shiftKey) }
        if flags.contains(.command) { mod |= UInt32(cmdKey) }
        return mod
    }

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        let fKeys: Set<UInt32> = [
            UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4),
            UInt32(kVK_F5), UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8),
            UInt32(kVK_F9), UInt32(kVK_F10), UInt32(kVK_F11), UInt32(kVK_F12),
            UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15), UInt32(kVK_F16),
            UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20)
        ]
        return fKeys.contains(keyCode)
    }

    private static func keyName(for code: UInt32) -> String {
        switch Int(code) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        default:
            if case .character(let c) = KeyTranslator.shared.translate(keyCode: UInt16(code), flags: []) {
                return c.uppercased()
            }
            return "Key(\(code))"
        }
    }
}

/// Manages customizable global Carbon hotkeys:
/// - Lock shortcut (user customizable, default: Control + Option + L)
/// - Dark-only unlock shortcut (Control + Option + U, never bypasses password-protected full_lock)
final class HotKeyManager {
    static let shared = HotKeyManager()

    private(set) var lockShortcut: ShortcutConfig = ShortcutConfig.load()

    private var lockHotKeyRef: EventHotKeyRef?
    private var unlockDarkHotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onLockTrigger: (() -> Void)?
    private var onUnlockDarkTrigger: (() -> Void)?

    private let signature: OSType = 0x5354534C // 'STSL'

    private init() {}

    func registerHotKeys(
        onLock: @escaping () -> Void,
        onUnlockDark: @escaping () -> Void
    ) {
        self.onLockTrigger = onLock
        self.onUnlockDarkTrigger = onUnlockDark
        installHandlerIfNeeded()
        applyLockShortcut(lockShortcut, save: false)
        registerDarkUnlockShortcut()
    }

    func applyLockShortcut(_ config: ShortcutConfig, save: Bool = true) {
        if let hk = lockHotKeyRef {
            UnregisterEventHotKey(hk)
            lockHotKeyRef = nil
        }

        lockShortcut = config
        if save {
            config.save()
        }

        guard config.enabled else { return }

        let lockID = EventHotKeyID(signature: signature, id: 1)
        RegisterEventHotKey(
            config.keyCode,
            config.carbonModifiers,
            lockID,
            GetApplicationEventTarget(),
            0,
            &lockHotKeyRef
        )
    }

    private func registerDarkUnlockShortcut() {
        if let hk = unlockDarkHotKeyRef {
            UnregisterEventHotKey(hk)
            unlockDarkHotKeyRef = nil
        }
        // Control + Option + U -> Unlock dark_only mode
        let unlockID = EventHotKeyID(signature: signature, id: 2)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_U),
            UInt32(controlKey | optionKey),
            unlockID,
            GetApplicationEventTarget(),
            0,
            &unlockDarkHotKeyRef
        )
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        _ = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return noErr }

                let mgr = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    if hotKeyID.id == 1 {
                        mgr.onLockTrigger?()
                    } else if hotKeyID.id == 2 {
                        mgr.onUnlockDarkTrigger?()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
    }

    func unregister() {
        if let hk = lockHotKeyRef {
            UnregisterEventHotKey(hk)
            lockHotKeyRef = nil
        }
        if let hk = unlockDarkHotKeyRef {
            UnregisterEventHotKey(hk)
            unlockDarkHotKeyRef = nil
        }
        if let h = handlerRef {
            RemoveEventHandler(h)
            handlerRef = nil
        }
    }
}

/// Small native macOS panel that captures a user's preferred shortcut key combination.
final class ShortcutRecorderController: NSWindowController {
    private var localMonitor: Any?
    private let onComplete: (ShortcutConfig) -> Void
    private var previousShortcut: ShortcutConfig

    init(current: ShortcutConfig, onComplete: @escaping (ShortcutConfig) -> Void) {
        self.previousShortcut = current
        self.onComplete = onComplete

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 175),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.text(en: "Set Launch Shortcut", ja: "起動ショートカット設定")
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.center()

        super.init(window: panel)
        buildUI(in: panel, current: current)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildUI(in panel: NSPanel, current: ShortcutConfig) {
        let content = NSView(frame: panel.contentRect(forFrameRect: panel.frame))

        let titleLabel = NSTextField(labelWithString: L10n.text(
            en: "Press your desired key combination now...",
            ja: "設定したいショートカットキーを押してください..."
        ))
        titleLabel.font = NSFont.boldSystemFont(ofSize: 14)
        titleLabel.alignment = .center
        titleLabel.frame = NSRect(x: 20, y: 122, width: 340, height: 24)
        content.addSubview(titleLabel)

        let hintLabel = NSTextField(labelWithString: L10n.text(
            en: "Current: \(current.displayString)  (Modifier + Key, or Function Key / Esc to cancel)",
            ja: "現在: \(current.displayString)（修飾キー＋キー、または Fキー / Esc でキャンセル）"
        ))
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.alignment = .center
        hintLabel.frame = NSRect(x: 16, y: 84, width: 348, height: 30)
        hintLabel.lineBreakMode = .byWordWrapping
        content.addSubview(hintLabel)

        let resetBtn = NSButton(
            title: L10n.text(en: "Reset Default (⌃⌥L)", ja: "初期値に戻す (⌃⌥L)"),
            target: self,
            action: #selector(resetClicked)
        )
        resetBtn.frame = NSRect(x: 20, y: 20, width: 155, height: 32)
        content.addSubview(resetBtn)

        let disableBtn = NSButton(
            title: L10n.text(en: "Disable Shortcut", ja: "ショートカット無効"),
            target: self,
            action: #selector(disableClicked)
        )
        disableBtn.frame = NSRect(x: 185, y: 20, width: 175, height: 32)
        content.addSubview(disableBtn)

        panel.contentView = content
    }

    func present() {
        // Temporarily pause current global hotkey so pressing it again doesn't trigger lock during recording
        HotKeyManager.shared.applyLockShortcut(
            ShortcutConfig(enabled: false, keyCode: previousShortcut.keyCode, carbonModifiers: previousShortcut.carbonModifiers),
            save: false
        )

        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let code = UInt32(event.keyCode)

            // Escape cancels without changing
            if code == UInt32(kVK_Escape) {
                self.finish(with: self.previousShortcut)
                return nil
            }

            let mods = ShortcutConfig.carbonModifiers(from: event.modifierFlags)
            // Require at least one modifier key (or a Function key F1-F20) so normal typing isn't hijacked
            guard mods != 0 || ShortcutConfig.isFunctionKey(code) else {
                NSSound.beep()
                return nil
            }

            let updated = ShortcutConfig(enabled: true, keyCode: code, carbonModifiers: mods)
            self.finish(with: updated)
            return nil
        }
    }

    @objc private func resetClicked() {
        finish(with: .defaultConfig)
    }

    @objc private func disableClicked() {
        var disabled = previousShortcut
        disabled.enabled = false
        finish(with: disabled)
    }

    private func finish(with config: ShortcutConfig) {
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
        window?.close()
        onComplete(config)
    }
}
