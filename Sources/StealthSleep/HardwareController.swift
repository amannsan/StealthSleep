import Foundation
import CoreGraphics
import IOKit
import IOKit.graphics
import IOKit.pwr_mgt
import ObjectiveC

/// Controls built-in display backlight (Apple Silicon DisplayServices + Intel IOKit fallback),
/// ambient light auto-brightness, keyboard backlight, and IOKit sleep assertions.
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

    // IOKit sleep prevention assertions
    private var displaySleepAssertionID: IOPMAssertionID = 0
    private var systemSleepAssertionID: IOPMAssertionID = 0
    private var hasDisplayAssertion = false
    private var hasSystemAssertion = false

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
    }

    var sleepAssertionsActive: Bool {
        return hasDisplayAssertion && hasSystemAssertion
    }

    // MARK: - Engage / Enforce / Restore

    func engageStealth() -> Bool {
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

        return true
    }

    /// Watchdog called periodically while locked to keep display & keyboard completely dark.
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
