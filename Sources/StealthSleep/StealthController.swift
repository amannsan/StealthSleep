import Foundation
import CoreGraphics
import ApplicationServices
import Carbon

enum StealthMode: String {
    case none = "none"
    case darkOnly = "dark_only"
    case fullLock = "full_lock"
}

enum LockResult {
    case locked(timeoutSeconds: Int?, clamshellActive: Bool)
    case alreadyLocked
    case failedAccessibility
    case failedEventTap
    case failedBrightnessAPI
    case failedClamshell(String)
}

/// Core controller that coordinates sleep assertions, display/keyboard blackout,
/// physical-only HID interception (letting AI synthetic events pass through),
/// and stealth macOS login password unlock.
final class StealthController {
    static let shared = StealthController()

    private(set) var mode: StealthMode = .none
    var isLocked: Bool { mode != .none }
    private(set) var lockedAt: Date?
    private(set) var timeoutDeadline: Date?

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var watchdogTimer: DispatchSourceTimer?
    private var timeoutTimer: DispatchSourceTimer?

    private var passwordBuffer: String = ""
    private var lastKeyInputAt: Date?
    private var isVerifying: Bool = false
    private var pendingCandidate: String?

    var onStateChanged: ((Bool) -> Void)?

    private let maxBufferLength = 128
    private let bufferIdleResetSeconds: TimeInterval = 20.0
    private let verifyQueue = DispatchQueue(label: "io.github.amannsan.StealthSleep.verify", qos: .userInteractive)
    private static let mutePrefKey = "StealthSleep.audio.muteWhileLocked"
    private static let clamshellPrefKey = "StealthSleep.clamshell.allowLidClosed"
    private var displayReconfigRegistered = false

    var muteSpeakersPreference: Bool {
        get { UserDefaults.standard.bool(forKey: Self.mutePrefKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.mutePrefKey) }
    }

    var clamshellPreference: Bool {
        get { UserDefaults.standard.bool(forKey: Self.clamshellPrefKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.clamshellPrefKey) }
    }

    private init() {
        // Pre-warm KeyTranslator on main thread
        _ = KeyTranslator.shared
    }

    var isAccessibilityTrusted: Bool {
        return AXIsProcessTrusted()
    }

    func requestAccessibilityPrompt() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Lock / Dark / Unlock

    @discardableResult
    func lock(timeoutSeconds: Int? = nil, muteOverride: Bool? = nil, clamshellOverride: Bool? = nil) -> LockResult {
        assert(Thread.isMainThread, "StealthController.lock must be called on main thread")

        if isLocked {
            return .alreadyLocked
        }

        guard HardwareController.shared.isBrightnessAPIAvailable else {
            return .failedBrightnessAPI
        }

        guard AXIsProcessTrusted() else {
            return .failedAccessibility
        }

        let explicitClamshell = (clamshellOverride == true)
        let wantClamshell = clamshellOverride ?? clamshellPreference

        // If user explicitly requested --clamshell, validate requirements upfront before darkening.
        if explicitClamshell {
            if !ClamshellController.shared.isOnACPower {
                return .failedClamshell(ClamshellController.EngageError.notOnACPower.rawValue)
            }
            if !ClamshellController.shared.isSudoersConfigured {
                return .failedClamshell(ClamshellController.EngageError.sudoersNotConfigured.rawValue)
            }
        }

        // CRITICAL SAFETY: Install and enable the CGEventTap BEFORE turning off the display.
        guard installEventTap() else {
            return .failedEventTap
        }

        let builtinID = HardwareController.shared.primaryBuiltinDisplayID()
        let shouldMute = muteOverride ?? muteSpeakersPreference
        guard HardwareController.shared.engageStealth(muteSpeakers: shouldMute) else {
            removeEventTap()
            return .failedBrightnessAPI
        }

        // Engage optional lid-closed clamshell mode if requested & on AC power
        var clamshellActive = false
        if wantClamshell {
            if let err = ClamshellController.shared.engage(mirrorOf: builtinID, onAutoDisengaged: { [weak self] _ in
                self?.onStateChanged?(self?.isLocked ?? false)
            }) {
                if explicitClamshell {
                    HardwareController.shared.restore()
                    removeEventTap()
                    return .failedClamshell(err.rawValue)
                }
                // Automatic fallback: if preference is ON but on battery, stay safely in lid-open mode
            } else {
                clamshellActive = true
            }
        }

        mode = .fullLock
        lockedAt = Date()
        passwordBuffer = ""
        lastKeyInputAt = nil
        pendingCandidate = nil

        registerDisplayReconfigurationCallback()
        startWatchdog()

        if let sec = timeoutSeconds, sec > 0 {
            startTimeoutTimer(seconds: sec)
        } else {
            timeoutDeadline = nil
        }

        onStateChanged?(true)
        return .locked(timeoutSeconds: timeoutSeconds, clamshellActive: clamshellActive)
    }

    /// Accessibility-free stealth blackout: turns off display & keyboard backlight,
    /// locks brightness at 0.0 via watchdog, and prevents display/system sleep.
    /// AI screen capture and Computer Use continue working at 100%.
    /// Unlock via `stealth-sleep unlock` or `Control + Option + U`.
    @discardableResult
    func engageDarkOnly(timeoutSeconds: Int? = nil, muteOverride: Bool? = nil, clamshellOverride: Bool? = nil) -> LockResult {
        assert(Thread.isMainThread, "StealthController.engageDarkOnly must be called on main thread")

        if isLocked {
            return .alreadyLocked
        }

        guard HardwareController.shared.isBrightnessAPIAvailable else {
            return .failedBrightnessAPI
        }

        let explicitClamshell = (clamshellOverride == true)
        let wantClamshell = clamshellOverride ?? clamshellPreference

        if explicitClamshell {
            if !ClamshellController.shared.isOnACPower {
                return .failedClamshell(ClamshellController.EngageError.notOnACPower.rawValue)
            }
            if !ClamshellController.shared.isSudoersConfigured {
                return .failedClamshell(ClamshellController.EngageError.sudoersNotConfigured.rawValue)
            }
        }

        let builtinID = HardwareController.shared.primaryBuiltinDisplayID()
        let shouldMute = muteOverride ?? muteSpeakersPreference
        guard HardwareController.shared.engageStealth(muteSpeakers: shouldMute) else {
            return .failedBrightnessAPI
        }

        var clamshellActive = false
        if wantClamshell {
            if let err = ClamshellController.shared.engage(mirrorOf: builtinID, onAutoDisengaged: { [weak self] _ in
                self?.onStateChanged?(self?.isLocked ?? false)
            }) {
                if explicitClamshell {
                    HardwareController.shared.restore()
                    return .failedClamshell(err.rawValue)
                }
            } else {
                clamshellActive = true
            }
        }

        mode = .darkOnly
        lockedAt = Date()
        passwordBuffer = ""
        lastKeyInputAt = nil
        pendingCandidate = nil

        registerDisplayReconfigurationCallback()
        startWatchdog()

        if let sec = timeoutSeconds, sec > 0 {
            startTimeoutTimer(seconds: sec)
        } else {
            timeoutDeadline = nil
        }

        onStateChanged?(true)
        return .locked(timeoutSeconds: timeoutSeconds, clamshellActive: clamshellActive)
    }

    func unlock(reason: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.unlock(reason: reason)
            }
            return
        }

        let wasLocked = isLocked
        stopTimeoutTimer()
        stopWatchdog()
        unregisterDisplayReconfigurationCallback()
        removeEventTap()

        ClamshellController.shared.disengage(reason: reason)

        passwordBuffer = ""
        lastKeyInputAt = nil
        pendingCandidate = nil
        mode = .none
        lockedAt = nil
        timeoutDeadline = nil

        if wasLocked {
            HardwareController.shared.restore()
            onStateChanged?(false)
        } else {
            HardwareController.shared.emergencyRestoreDisplayBrightness()
        }
    }

    // MARK: - Display Reconfiguration Callback (Immediate Blackout on Lid Reopen)

    private static let displayReconfigCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard !flags.contains(.beginConfigurationFlag), let userInfo else { return }
        let controller = Unmanaged<StealthController>.fromOpaque(userInfo).takeUnretainedValue()
        DispatchQueue.main.async {
            if controller.isLocked {
                HardwareController.shared.enforceDarkness()
            }
        }
    }

    private func registerDisplayReconfigurationCallback() {
        guard !displayReconfigRegistered else { return }
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        if CGDisplayRegisterReconfigurationCallback(Self.displayReconfigCallback, selfPtr) == .success {
            displayReconfigRegistered = true
        }
    }

    private func unregisterDisplayReconfigurationCallback() {
        guard displayReconfigRegistered else { return }
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRemoveReconfigurationCallback(Self.displayReconfigCallback, selfPtr)
        displayReconfigRegistered = false
    }

    // MARK: - CGEventTap

    private func installEventTap() -> Bool {
        removeEventTap()

        var mask: CGEventMask = 0
        let eventTypes: [CGEventType] = [
            .keyDown,
            .keyUp,
            .flagsChanged,
            .leftMouseDown,
            .leftMouseUp,
            .rightMouseDown,
            .rightMouseUp,
            .otherMouseDown,
            .otherMouseUp,
            .mouseMoved,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged,
            .scrollWheel
        ]
        for t in eventTypes {
            mask |= (1 << t.rawValue)
        }
        // NX_SYSDEFINED (14): media keys (brightness up/down, volume, mission control)
        mask |= (1 << 14)
        // Trackpad gesture events (29, 30, 31)
        mask |= (1 << 29) | (1 << 30) | (1 << 31)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo -> Unmanaged<CGEvent>? in
                guard let userInfo else {
                    return Unmanaged.passUnretained(event)
                }
                let controller = Unmanaged<StealthController>.fromOpaque(userInfo).takeUnretainedValue()
                return controller.handleEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        guard CGEvent.tapIsEnabled(tap: tap) else {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(tap)
            return false
        }

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    private func removeEventTap() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                runLoopSource = nil
            }
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
    }

    private func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        guard isLocked else {
            return Unmanaged.passUnretained(event)
        }

        // Physical hardware HID events have sourcePID == 0; programmatic AI / app synthetic events have PID > 0.
        let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
        if sourcePID != 0 {
            return Unmanaged.passUnretained(event)
        }

        if type == .keyDown {
            processPhysicalKeyDown(event)
        }

        return nil
    }

    private func processPhysicalKeyDown(_ event: CGEvent) {
        let now = Date()

        // Ignore residual hotkey chord immediately after engagement
        if let lockedAt, now.timeIntervalSince(lockedAt) < 0.35 {
            if event.flags.contains(.maskCommand) || event.flags.contains(.maskControl) || event.flags.contains(.maskAlternate) {
                return
            }
        }

        if let last = lastKeyInputAt, now.timeIntervalSince(last) > bufferIdleResetSeconds {
            passwordBuffer = ""
        }
        lastKeyInputAt = now

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let action = KeyTranslator.shared.translate(keyCode: keyCode, flags: event.flags)

        switch action {
        case .submit:
            let candidate = passwordBuffer
            passwordBuffer = ""
            guard !candidate.isEmpty else { return }
            enqueuePasswordVerification(candidate)

        case .backspace:
            if !passwordBuffer.isEmpty {
                passwordBuffer.removeLast()
            }

        case .clear:
            passwordBuffer = ""

        case .character(let chars):
            if passwordBuffer.count + chars.count <= maxBufferLength {
                passwordBuffer.append(chars)
            }

        case .ignore:
            break
        }
    }

    private func enqueuePasswordVerification(_ candidate: String) {
        if isVerifying {
            pendingCandidate = candidate
            return
        }
        runPasswordVerification(candidate)
    }

    private func runPasswordVerification(_ candidate: String) {
        isVerifying = true
        verifyQueue.async { [weak self] in
            let ok = PasswordVerifier.verifyCurrentUserPassword(candidate)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isVerifying = false

                if ok && self.isLocked {
                    self.pendingCandidate = nil
                    self.unlock(reason: "password")
                    return
                }

                if let next = self.pendingCandidate, self.isLocked {
                    self.pendingCandidate = nil
                    self.runPasswordVerification(next)
                }
            }
        }
    }

    // MARK: - Timers

    private func startWatchdog() {
        stopWatchdog()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // In fullLock, physical brightness keys are already blocked by CGEventTap, so 1.0s with timer coalescing
        // keeps CPU usage near 0.0%. In darkOnly, poll at 0.25s to immediately snap brightness back if keys are pressed.
        if mode == .fullLock {
            timer.schedule(deadline: .now() + 1.0, repeating: 1.0, leeway: .milliseconds(200))
        } else {
            timer.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(50))
        }
        timer.setEventHandler { [weak self] in
            guard let self, self.isLocked else { return }
            HardwareController.shared.enforceDarkness()
            ClamshellController.shared.enforcePowerProtect()
            if let tap = self.eventTap, !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        }
        timer.resume()
        watchdogTimer = timer
    }

    private func stopWatchdog() {
        watchdogTimer?.cancel()
        watchdogTimer = nil
    }

    private func startTimeoutTimer(seconds: Int) {
        stopTimeoutTimer()
        timeoutDeadline = Date().addingTimeInterval(TimeInterval(seconds))
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .seconds(seconds))
        timer.setEventHandler { [weak self] in
            self?.unlock(reason: "timeout")
        }
        timer.resume()
        timeoutTimer = timer
    }

    private func stopTimeoutTimer() {
        timeoutTimer?.cancel()
        timeoutTimer = nil
    }

    // MARK: - Status

    func statusJSON() -> String {
        let hw = HardwareController.shared
        let displayID = hw.primaryBuiltinDisplayID()
        let brightness = hw.getDisplayBrightness(displayID) ?? -1.0
        let remaining: Int
        if let deadline = timeoutDeadline {
            remaining = max(0, Int(ceil(deadline.timeIntervalSinceNow)))
        } else {
            remaining = -1
        }
        let secureInput = IsSecureEventInputEnabled()
        let cs = ClamshellController.shared
        let dict: [String: Any] = [
            "locked": isLocked,
            "mode": mode.rawValue,
            "accessibilityTrusted": isAccessibilityTrusted,
            "sleepAssertionsActive": hw.sleepAssertionsActive,
            "brightnessBackend": hw.brightnessBackendName,
            "builtinDisplayID": Int(displayID),
            "externalDisplayCount": hw.externalDisplayCount,
            "currentBrightness": Double(String(format: "%.4f", brightness)) ?? Double(brightness),
            "muteSpeakersOption": muteSpeakersPreference,
            "speakersMutedByStealth": hw.isSpeakersMutedByStealth,
            "clamshellOption": clamshellPreference,
            "clamshellActive": cs.isActive,
            "clamshellSudoersReady": cs.isSudoersConfigured,
            "onACPower": cs.isOnACPower,
            "virtualDisplayID": Int(cs.virtualDisplayID),
            "remainingTimeoutSeconds": remaining,
            "secureEventInputEnabled": secureInput,
            "pid": Int(getpid())
        ]
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{\"locked\":\(isLocked)}"
    }
}
