import Foundation
import CoreAudio
import CoreGraphics
import IOKit
import IOKit.graphics
import IOKit.pwr_mgt
import ObjectiveC

/// Controls built-in display backlight (Apple Silicon DisplayServices + Intel IOKit fallback),
/// ambient light auto-brightness, keyboard backlight, optional CoreAudio speaker mute,
/// and IOKit sleep assertions.
final class HardwareController {
    static let shared = HardwareController()

    // DisplayServices function pointer types (Apple Silicon & Apple Displays)
    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias GetAmbientFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Bool>) -> Int32
    private typealias SetAmbientFn = @convention(c) (CGDirectDisplayID, Bool) -> Int32

    private var dsHandle: UnsafeMutableRawPointer?
    private var getBrightnessFn: GetBrightnessFn?
    private var setBrightnessFn: SetBrightnessFn?
    private var getAmbientFn: GetAmbientFn?
    private var setAmbientFn: SetAmbientFn?

    // CoreBrightness (Keyboard Backlight)
    private var cbHandle: UnsafeMutableRawPointer?
    private var kbClient: NSObject?
    private let keyboardID: UInt64 = 1

    // Saved state to restore on unlock
    private var savedDisplayStates: [(id: CGDirectDisplayID, brightness: Float, ambientEnabled: Bool?)] = []
    private var savedKeyboardBrightness: Float?
    private var savedKeyboardAutoBrightness: Bool?

    // CoreAudio speaker mute state
    private var muteEnforcementActive = false
    private var savedAudioDeviceID: AudioDeviceID?
    private var savedAudioWasMuted: Bool?

    // IOKit sleep prevention assertions (3-layer anti-sleep & anti-auto-lock)
    private var displaySleepAssertionID: IOPMAssertionID = 0
    private var systemSleepAssertionID: IOPMAssertionID = 0
    private var userActivityAssertionID: IOPMAssertionID = 0
    private var hasDisplayAssertion = false
    private var hasSystemAssertion = false
    private var hasUserActivityAssertion = false
    private var lastUserActivityHeartbeat: Date?
    private let userActivityHeartbeatInterval: TimeInterval = 30.0

    private let minRestoreBrightness: Float = 0.40

    private init() {
        loadDisplayServices()
        loadCoreBrightness()
    }

    deinit {
        releaseSleepAssertions()
        if let h = dsHandle { dlclose(h) }
        if let h = cbHandle { dlclose(h) }
    }

    private func loadDisplayServices() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }
        dsHandle = handle
        if let sym = dlsym(handle, "DisplayServicesGetBrightness") {
            getBrightnessFn = unsafeBitCast(sym, to: GetBrightnessFn.self)
        }
        if let sym = dlsym(handle, "DisplayServicesSetBrightness") {
            setBrightnessFn = unsafeBitCast(sym, to: SetBrightnessFn.self)
        }
        if let sym = dlsym(handle, "DisplayServicesAmbientLightCompensationEnabled") {
            getAmbientFn = unsafeBitCast(sym, to: GetAmbientFn.self)
        }
        if let sym = dlsym(handle, "DisplayServicesEnableAmbientLightCompensation") {
            setAmbientFn = unsafeBitCast(sym, to: SetAmbientFn.self)
        }
    }

    private func loadCoreBrightness() {
        let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }
        cbHandle = handle
        if let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
            kbClient = cls.init()
        }
    }

    // MARK: - Display Discovery

    func activeDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        guard count > 0 else { return [CGMainDisplayID()] }

        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetActiveDisplayList(count, &displays, &count)
        return Array(displays.prefix(Int(count)))
    }

    func builtinDisplayIDs() -> [CGDirectDisplayID] {
        let builtins = activeDisplayIDs().filter { CGDisplayIsBuiltin($0) != 0 }
        return builtins.isEmpty ? [CGMainDisplayID()] : builtins
    }

    var hasBuiltinDisplay: Bool {
        activeDisplayIDs().contains { CGDisplayIsBuiltin($0) != 0 }
    }

    var externalDisplayCount: Int {
        activeDisplayIDs().filter { CGDisplayIsBuiltin($0) == 0 }.count
    }

    func primaryBuiltinDisplayID() -> CGDirectDisplayID {
        return builtinDisplayIDs().first ?? CGMainDisplayID()
    }

    // MARK: - Brightness (DisplayServices primary + IOKit Intel fallback)

    func getDisplayBrightness(_ displayID: CGDirectDisplayID) -> Float? {
        if let fn = getBrightnessFn {
            var value: Float = -1.0
            if fn(displayID, &value) == 0 {
                return value
            }
        }
        return getDisplayBrightnessIOKit()
    }

    @discardableResult
    func setDisplayBrightness(_ displayID: CGDirectDisplayID, value: Float) -> Bool {
        let clamped = max(0.0, min(1.0, value))
        if let fn = setBrightnessFn, fn(displayID, clamped) == 0 {
            return true
        }
        return setDisplayBrightnessIOKit(clamped)
    }

    private func getDisplayBrightnessIOKit() -> Float? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iter) == kIOReturnSuccess else {
            return nil
        }
        defer { IOObjectRelease(iter) }

        var service = IOIteratorNext(iter)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iter)
            }
            var val: Float = -1.0
            if IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &val) == kIOReturnSuccess {
                return val
            }
        }
        return nil
    }

    private func setDisplayBrightnessIOKit(_ value: Float) -> Bool {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iter) == kIOReturnSuccess else {
            return false
        }
        defer { IOObjectRelease(iter) }

        var updated = false
        var service = IOIteratorNext(iter)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iter)
            }
            if IODisplaySetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, value) == kIOReturnSuccess {
                updated = true
            }
        }
        return updated
    }

    func getAmbientLightCompensation(_ displayID: CGDirectDisplayID) -> Bool? {
        guard let fn = getAmbientFn else { return nil }
        var enabled = false
        let ret = fn(displayID, &enabled)
        return ret == 0 ? enabled : nil
    }

    @discardableResult
    func setAmbientLightCompensation(_ displayID: CGDirectDisplayID, enabled: Bool) -> Bool {
        guard let fn = setAmbientFn else { return false }
        return fn(displayID, enabled) == 0
    }

    var brightnessBackendName: String {
        let id = primaryBuiltinDisplayID()
        if let fn = getBrightnessFn {
            var val: Float = -1
            if fn(id, &val) == 0 && setBrightnessFn != nil {
                return "DisplayServices"
            }
        }
        if getDisplayBrightnessIOKit() != nil {
            return "IOKit"
        }
        return "Unavailable"
    }

    var isBrightnessAPIAvailable: Bool {
        return brightnessBackendName != "Unavailable"
    }

    // MARK: - Keyboard Backlight

    var isKeyboardBacklightAvailable: Bool {
        guard let client = kbClient else { return false }
        let sel = NSSelectorFromString("brightnessForKeyboard:")
        return client.responds(to: sel)
    }

    func getKeyboardBrightness() -> Float? {
        guard let client = kbClient else { return nil }
        let sel = NSSelectorFromString("brightnessForKeyboard:")
        guard client.responds(to: sel),
              let imp = class_getMethodImplementation(type(of: client), sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Float
        let fn = unsafeBitCast(imp, to: Fn.self)
        let val = fn(client, sel, keyboardID)
        return val.isNaN ? nil : val
    }

    private func setKeyboardBrightness(_ value: Float) {
        guard let client = kbClient else { return }
        let sel = NSSelectorFromString("setBrightness:forKeyboard:")
        guard client.responds(to: sel),
              let imp = class_getMethodImplementation(type(of: client), sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool
        let fn = unsafeBitCast(imp, to: Fn.self)
        _ = fn(client, sel, max(0.0, min(1.0, value)), keyboardID)
    }

    private func getKeyboardAutoBrightness() -> Bool? {
        guard let client = kbClient else { return nil }
        let sel = NSSelectorFromString("isAutoBrightnessEnabledForKeyboard:")
        guard client.responds(to: sel),
              let imp = class_getMethodImplementation(type(of: client), sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Bool
        let fn = unsafeBitCast(imp, to: Fn.self)
        return fn(client, sel, keyboardID)
    }

    private func setKeyboardAutoBrightness(_ enabled: Bool) {
        guard let client = kbClient else { return }
        let sel = NSSelectorFromString("enableAutoBrightness:forKeyboard:")
        guard client.responds(to: sel),
              let imp = class_getMethodImplementation(type(of: client), sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool, UInt64) -> Bool
        let fn = unsafeBitCast(imp, to: Fn.self)
        _ = fn(client, sel, enabled, keyboardID)
    }

    // MARK: - Speaker Mute (CoreAudio)

    private func defaultOutputAudioDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &size,
            &deviceID
        )
        return (status == noErr && deviceID != 0) ? deviceID : nil
    }

    private func muteAddress(for element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
    }

    private func supportedMuteElements(for deviceID: AudioDeviceID) -> [AudioObjectPropertyElement] {
        var mainAddr = muteAddress(for: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(deviceID, &mainAddr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(deviceID, &mainAddr, &settable) == noErr, settable.boolValue {
                return [kAudioObjectPropertyElementMain]
            }
        }
        // Fallback to stereo left/right channels if master channel mute is unsupported
        var channels: [AudioObjectPropertyElement] = []
        for ch: UInt32 in [1, 2] {
            var chAddr = muteAddress(for: ch)
            if AudioObjectHasProperty(deviceID, &chAddr) {
                var settable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(deviceID, &chAddr, &settable) == noErr, settable.boolValue {
                    channels.append(ch)
                }
            }
        }
        return channels
    }

    var isAudioMuteAvailable: Bool {
        guard let deviceID = defaultOutputAudioDeviceID() else { return false }
        return !supportedMuteElements(for: deviceID).isEmpty
    }

    func getAudioMuted(deviceID: AudioDeviceID? = nil) -> Bool? {
        guard let dev = deviceID ?? defaultOutputAudioDeviceID() else { return nil }
        let elements = supportedMuteElements(for: dev)
        guard let first = elements.first else { return nil }
        var addr = muteAddress(for: first)
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : nil
    }

    @discardableResult
    private func setAudioMuted(_ muted: Bool, deviceID: AudioDeviceID? = nil) -> Bool {
        guard let dev = deviceID ?? defaultOutputAudioDeviceID() else { return false }
        let elements = supportedMuteElements(for: dev)
        guard !elements.isEmpty else { return false }
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var anySet = false
        for el in elements {
            var addr = muteAddress(for: el)
            if AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &value) == noErr {
                anySet = true
            }
        }
        return anySet
    }

    var isSpeakersMutedByStealth: Bool {
        return muteEnforcementActive
    }

    // MARK: - Sleep Prevention (IOKit IOPMAssertion)

    private func acquireSleepAssertions() {
        let reason = "StealthSleep keeping display and system awake for AI operation" as CFString
        if !hasDisplayAssertion {
            let ret = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &displaySleepAssertionID
            )
            hasDisplayAssertion = (ret == kIOReturnSuccess)
        }
        if !hasSystemAssertion {
            let ret = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &systemSleepAssertionID
            )
            hasSystemAssertion = (ret == kIOReturnSuccess)
        }
        declareUserActivityHeartbeat(force: true)
    }

    /// Periodically resets macOS kernel idle timers so display sleep, screen savers,
    /// and idle-triggered OS Lock Screen can never engage during long unattended runs.
    private func declareUserActivityHeartbeat(force: Bool = false) {
        let now = Date()
        if !force, let last = lastUserActivityHeartbeat, now.timeIntervalSince(last) < userActivityHeartbeatInterval {
            return
        }
        let ret = IOPMAssertionDeclareUserActivity(
            "StealthSleep anti-sleep & anti-lock heartbeat" as CFString,
            kIOPMUserActiveLocal,
            &userActivityAssertionID
        )
        if ret == kIOReturnSuccess {
            hasUserActivityAssertion = true
            lastUserActivityHeartbeat = now
        }
    }

    private func releaseSleepAssertions() {
        if hasDisplayAssertion {
            IOPMAssertionRelease(displaySleepAssertionID)
            displaySleepAssertionID = 0
            hasDisplayAssertion = false
        }
        if hasSystemAssertion {
            IOPMAssertionRelease(systemSleepAssertionID)
            systemSleepAssertionID = 0
            hasSystemAssertion = false
        }
        if hasUserActivityAssertion {
            IOPMAssertionRelease(userActivityAssertionID)
            userActivityAssertionID = 0
            hasUserActivityAssertion = false
        }
        lastUserActivityHeartbeat = nil
    }

    var sleepAssertionsActive: Bool {
        return hasDisplayAssertion && hasSystemAssertion
    }

    // MARK: - Engage / Enforce / Restore

    func engageStealth(muteSpeakers: Bool) -> Bool {
        guard isBrightnessAPIAvailable else { return false }

        acquireSleepAssertions()

        savedDisplayStates.removeAll()
        var anySet = false
        for id in builtinDisplayIDs() {
            let currentBrightness = getDisplayBrightness(id) ?? minRestoreBrightness
            let restoreTarget = currentBrightness > 0.05 ? currentBrightness : minRestoreBrightness
            let currentAmbient = getAmbientLightCompensation(id)
            savedDisplayStates.append((id: id, brightness: restoreTarget, ambientEnabled: currentAmbient))

            if currentAmbient == true {
                _ = setAmbientLightCompensation(id, enabled: false)
            }
            if setDisplayBrightness(id, value: 0.0) {
                anySet = true
            }
        }

        guard anySet else {
            releaseSleepAssertions()
            savedDisplayStates.removeAll()
            return false
        }

        // Turn off keyboard backlight if supported on this Mac
        if isKeyboardBacklightAvailable {
            savedKeyboardAutoBrightness = getKeyboardAutoBrightness()
            savedKeyboardBrightness = getKeyboardBrightness()
            if savedKeyboardAutoBrightness == true {
                setKeyboardAutoBrightness(false)
            }
            setKeyboardBrightness(0.0)
        }

        // Optionally mute speakers and save previous mute state for clean restoration
        if muteSpeakers, let dev = defaultOutputAudioDeviceID() {
            savedAudioDeviceID = dev
            savedAudioWasMuted = getAudioMuted(deviceID: dev)
            if setAudioMuted(true, deviceID: dev) {
                muteEnforcementActive = true
            }
        } else {
            muteEnforcementActive = false
            savedAudioDeviceID = nil
            savedAudioWasMuted = nil
        }

        return true
    }

    /// Watchdog called periodically while locked to keep display, keyboard, and optional mute enforced.
    func enforceDarkness() {
        for state in savedDisplayStates {
            if getAmbientLightCompensation(state.id) == true {
                _ = setAmbientLightCompensation(state.id, enabled: false)
            }
            if let current = getDisplayBrightness(state.id), current > 0.001 {
                _ = setDisplayBrightness(state.id, value: 0.0)
            }
        }
        if isKeyboardBacklightAvailable, let kb = getKeyboardBrightness(), kb > 0.001 {
            setKeyboardBrightness(0.0)
        }
        if muteEnforcementActive {
            if let currentMuted = getAudioMuted(), !currentMuted {
                _ = setAudioMuted(true)
            }
        }
        declareUserActivityHeartbeat()
    }

    func restore() {
        if savedDisplayStates.isEmpty {
            emergencyRestoreDisplayBrightness()
        } else {
            for state in savedDisplayStates {
                if let ambient = state.ambientEnabled {
                    _ = setAmbientLightCompensation(state.id, enabled: ambient)
                }
                _ = setDisplayBrightness(state.id, value: state.brightness)
            }
            savedDisplayStates.removeAll()
        }

        if let kbAuto = savedKeyboardAutoBrightness {
            setKeyboardAutoBrightness(kbAuto)
            savedKeyboardAutoBrightness = nil
        }
        if let kbVal = savedKeyboardBrightness {
            setKeyboardBrightness(kbVal)
            savedKeyboardBrightness = nil
        }

        if muteEnforcementActive {
            if let wasMuted = savedAudioWasMuted, let dev = savedAudioDeviceID {
                _ = setAudioMuted(wasMuted, deviceID: dev)
            }
            muteEnforcementActive = false
            savedAudioDeviceID = nil
            savedAudioWasMuted = nil
        }

        releaseSleepAssertions()
    }

    /// Emergency failsafe if CLI `unlock` is invoked when the app isn't running.
    func emergencyRestoreDisplayBrightness() {
        for id in builtinDisplayIDs() {
            let current = getDisplayBrightness(id) ?? 0.0
            if current < 0.1 {
                _ = setDisplayBrightness(id, value: minRestoreBrightness)
            }
            _ = setAmbientLightCompensation(id, enabled: true)
        }
    }
}
