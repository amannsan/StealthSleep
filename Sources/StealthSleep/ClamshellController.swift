import Foundation
import CoreGraphics
import IOKit.ps
import ObjectiveC

/// Manages optional lid-closed clamshell operation (AC power only):
/// - Creates a native CGVirtualDisplay mirrored to the built-in display so AI screenshots
///   and Computer Use continue uninterrupted when the lid closes and disconnects the panel.
/// - Controls `pmset -a disablesleep 1/0` via a minimal least-privilege sudoers entry.
/// - Monitors AC power in real time (Power Protect): immediately reverts `disablesleep 0`
///   if the power cable is unplugged.
/// - Spawns a tiny crash-guard process so even `kill -9` restores `disablesleep 0` within 2s.
final class ClamshellController {
    static let shared = ClamshellController()

    static let sudoersPath = "/etc/sudoers.d/stealth-sleep"

    private(set) var isActive: Bool = false
    private(set) var virtualDisplayID: CGDirectDisplayID = 0

    private var virtualDisplayObject: AnyObject?
    private var crashGuardProcess: Process?
    private var powerRunLoopSource: CFRunLoopSource?
    private var onAutoDisengaged: ((String) -> Void)?

    private init() {}

    deinit {
        disengage(reason: "deinit")
    }

    // MARK: - Capabilities & Power State

    var isVirtualDisplayAPIAvailable: Bool {
        return NSClassFromString("CGVirtualDisplay") != nil
            && NSClassFromString("CGVirtualDisplayDescriptor") != nil
            && NSClassFromString("CGVirtualDisplaySettings") != nil
            && NSClassFromString("CGVirtualDisplayMode") != nil
    }

    var isOnACPower: Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let powerType = IOPSGetProvidingPowerSourceType(blob)?.takeRetainedValue() as String? else {
            // Desktop Macs without batteries do not report battery power
            return true
        }
        return powerType == (kIOPMACPowerKey as String)
    }

    var powerSourceDescription: String {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let powerType = IOPSGetProvidingPowerSourceType(blob)?.takeRetainedValue() as String? else {
            return "AC Power"
        }
        return powerType
    }

    /// Checks whether passwordless `sudo -n /usr/bin/pmset -a disablesleep 0/1` is configured.
    var isSudoersConfigured: Bool {
        guard FileManager.default.fileExists(atPath: Self.sudoersPath) else {
            return false
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-n", "-l", "/usr/bin/pmset"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Engage / Disengage

    enum EngageError: String {
        case notOnACPower = "ac_power_required"
        case virtualDisplayUnavailable = "virtual_display_unavailable"
        case virtualDisplayFailed = "virtual_display_failed"
        case sudoersNotConfigured = "clamshell_setup_required"
        case pmsetFailed = "pmset_failed"
    }

    func engage(mirrorOf builtinID: CGDirectDisplayID, onAutoDisengaged: @escaping (String) -> Void) -> EngageError? {
        assert(Thread.isMainThread, "ClamshellController.engage must be called on main thread")

        if isActive { return nil }

        guard isOnACPower else {
            return .notOnACPower
        }
        guard isVirtualDisplayAPIAvailable else {
            return .virtualDisplayUnavailable
        }
        guard isSudoersConfigured else {
            return .sudoersNotConfigured
        }

        // 1. Create a virtual display matching the built-in display resolution & mirror it
        guard createVirtualDisplay(matching: builtinID) else {
            return .virtualDisplayFailed
        }

        // 2. Disable lid-close sleep via least-privilege sudoers rule
        guard setDisableSleep(true) else {
            destroyVirtualDisplay()
            return .pmsetFailed
        }

        isActive = true
        self.onAutoDisengaged = onAutoDisengaged

        // 3. Start crash-guard failsafe and real-time AC power watcher
        startCrashGuard()
        startPowerSourceMonitor()

        return nil
    }

    func enforcePowerProtect() {
        guard isActive else { return }
        if !isOnACPower {
            disengage(reason: "ac_power_unplugged")
        }
    }

    func disengage(reason: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.disengage(reason: reason)
            }
            return
        }

        let wasActive = isActive
        isActive = false

        stopPowerSourceMonitor()
        stopCrashGuard()

        if wasActive || reason == "emergency" {
            _ = setDisableSleep(false)
        }

        destroyVirtualDisplay()

        if wasActive {
            let cb = onAutoDisengaged
            onAutoDisengaged = nil
            if reason == "ac_power_unplugged" {
                cb?(reason)
            }
        }
    }

    // MARK: - Virtual Display (CGVirtualDisplay Private API)

    private func createVirtualDisplay(matching builtinID: CGDirectDisplayID) -> Bool {
        destroyVirtualDisplay()

        guard let descCls = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let dispCls = NSClassFromString("CGVirtualDisplay") as? NSObject.Type,
              let settingsCls = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let modeCls = NSClassFromString("CGVirtualDisplayMode") as? NSObject.Type else {
            return false
        }

        // Match built-in logical resolution so AI coordinate space stays consistent when lid closes
        let logicalW = max(1280, min(3840, Int(CGDisplayPixelsWide(builtinID))))
        let logicalH = max(800, min(2400, Int(CGDisplayPixelsHigh(builtinID))))
        let maxW = UInt32(logicalW * 2)
        let maxH = UInt32(logicalH * 2)

        let desc = descCls.init()
        desc.setValue("StealthSleep Clamshell Display", forKey: "name")
        desc.setValue(NSNumber(value: maxW), forKey: "maxPixelsWide")
        desc.setValue(NSNumber(value: maxH), forKey: "maxPixelsHigh")
        desc.setValue(NSValue(size: NSSize(width: 300, height: 190)), forKey: "sizeInMillimeters")
        desc.setValue(NSNumber(value: UInt32(0x1337)), forKey: "vendorID")
        desc.setValue(NSNumber(value: UInt32(0x5353)), forKey: "productID")
        desc.setValue(NSNumber(value: UInt32(0x0001)), forKey: "serialNum")
        desc.setValue(DispatchQueue.main, forKey: "queue")

        let allocSel = NSSelectorFromString("alloc")
        let initSel = NSSelectorFromString("initWithDescriptor:")
        typealias AllocFn = @convention(c) (AnyClass, Selector) -> AnyObject
        typealias InitDescFn = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?

        guard let dispMeta = object_getClass(dispCls),
              let dispAllocImp = class_getMethodImplementation(dispMeta, allocSel),
              let dispInitImp = class_getMethodImplementation(dispCls, initSel) else {
            return false
        }

        let dispAlloc = unsafeBitCast(dispAllocImp, to: AllocFn.self)
        let dispInit = unsafeBitCast(dispInitImp, to: InitDescFn.self)
        let rawDisp = dispAlloc(dispCls, allocSel)
        guard let vdisp = dispInit(rawDisp, initSel, desc) else {
            return false
        }

        let modeInitSel = NSSelectorFromString("initWithWidth:height:refreshRate:")
        typealias ModeInitFn = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> AnyObject?
        guard let modeMeta = object_getClass(modeCls),
              let modeAllocImp = class_getMethodImplementation(modeMeta, allocSel),
              let modeInitImp = class_getMethodImplementation(modeCls, modeInitSel) else {
            return false
        }

        let modeAlloc = unsafeBitCast(modeAllocImp, to: AllocFn.self)
        let modeInit = unsafeBitCast(modeInitImp, to: ModeInitFn.self)
        guard let mode = modeInit(modeAlloc(modeCls, allocSel), modeInitSel, UInt32(logicalW), UInt32(logicalH), 60.0) else {
            return false
        }

        let settings = settingsCls.init()
        settings.setValue(NSNumber(value: UInt32(1)), forKey: "hiDPI")
        settings.setValue([mode], forKey: "modes")

        let applySel = NSSelectorFromString("applySettings:")
        typealias ApplyFn = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        guard let applyImp = class_getMethodImplementation(dispCls, applySel) else {
            return false
        }
        let applyFn = unsafeBitCast(applyImp, to: ApplyFn.self)
        guard applyFn(vdisp, applySel, settings) else {
            return false
        }

        let vID = (vdisp.value(forKey: "displayID") as? UInt32) ?? 0
        guard vID != 0 else {
            return false
        }

        self.virtualDisplayObject = vdisp
        self.virtualDisplayID = vID

        // Mirror virtual display to built-in display so open windows never scatter when created,
        // and seamlessly remain on the virtual display when the lid closes.
        var configRef: CGDisplayConfigRef?
        if CGBeginDisplayConfiguration(&configRef) == .success, let cfg = configRef {
            CGConfigureDisplayMirrorOfDisplay(cfg, vID, builtinID)
            CGCompleteDisplayConfiguration(cfg, .forSession)
        }

        return true
    }

    private func destroyVirtualDisplay() {
        if virtualDisplayID != 0 {
            var configRef: CGDisplayConfigRef?
            if CGBeginDisplayConfiguration(&configRef) == .success, let cfg = configRef {
                CGConfigureDisplayMirrorOfDisplay(cfg, virtualDisplayID, kCGNullDirectDisplay)
                CGCompleteDisplayConfiguration(cfg, .forSession)
            }
            virtualDisplayID = 0
        }
        virtualDisplayObject = nil
    }

    // MARK: - pmset disablesleep Control

    @discardableResult
    func setDisableSleep(_ disabled: Bool) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        proc.arguments = ["-n", "/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Crash Guard (Reverts disablesleep 0 within 2s even if app is killed with SIGKILL)

    private func startCrashGuard() {
        stopCrashGuard()
        let myPID = getpid()
        let script = "while kill -0 \(myPID) 2>/dev/null; do sleep 2; done; /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0 >/dev/null 2>&1"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", script]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            crashGuardProcess = proc
        } catch {
            crashGuardProcess = nil
        }
    }

    private func stopCrashGuard() {
        if let proc = crashGuardProcess {
            if proc.isRunning {
                proc.terminate()
            }
            crashGuardProcess = nil
        }
    }

    // MARK: - Real-Time AC Power Monitor (Power Protect)

    private func startPowerSourceMonitor() {
        stopPowerSourceMonitor()
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let unmanagedSrc = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let controller = Unmanaged<ClamshellController>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async {
                controller.enforcePowerProtect()
            }
        }, selfPtr) else {
            return
        }
        let src = unmanagedSrc.takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        powerRunLoopSource = src
    }

    private func stopPowerSourceMonitor() {
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
            powerRunLoopSource = nil
        }
    }
}
