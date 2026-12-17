import AppKit
import CoreGraphics
import Foundation

private let appVersion = "1.2.0"

private func printUsage() {
    print("""
    StealthSleep \(appVersion) - Zero-interference Fake Sleep for macOS AI Computer Use

    Usage:
      stealth-sleep lock [options]          Start password-protected fake sleep
      stealth-sleep dark [options]          Darken screen & prevent sleep without Accessibility
      stealth-sleep unlock                  Immediately unlock & restore brightness/audio/sleep
      stealth-sleep status                  Print current state, permissions, brightness & clamshell as JSON
      stealth-sleep doctor                  Check display API, audio mute, virtual display & permissions
      stealth-sleep clamshell-setup         ⚠️ One-time setup for optional lid-closed mode (AC only, sudo)
      stealth-sleep clamshell-remove        Remove lid-closed sudoers rule & ensure disablesleep 0
      stealth-sleep start                   Launch the menu bar app
      stealth-sleep quit                    Safely unlock and quit the menu bar app
      stealth-sleep --version               Print version
      stealth-sleep help                    Show this help

    Lock / Dark Options:
      --mute / --no-mute                    Override speaker mute (mutes all audio outputs incl. alerts)
      --clamshell / --no-clamshell          ⚠️ Override lid-closed mode (AC power only; heat warning applies)
      --timeout <sec>                       Auto-restore after <sec> seconds

    Global Shortcuts (customizable from the menu bar app):
      Control + Option + L (default)        Start full StealthSleep lock (editable or disableable)
      Control + Option + U                  Unlock `dark` mode only (never bypasses password lock)

    Unlocking full lock:
      Type your macOS login password blindly and press Return.
      (Works even while Japanese/other IME is active; Esc clears buffer, Delete removes 1 char)
    """)
}

private func resolveAppBundlePath() -> String? {
    let fm = FileManager.default

    if let execPath = Bundle.main.executablePath {
        let resolved = URL(fileURLWithPath: execPath).resolvingSymlinksInPath()
        let candidate = resolved
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if candidate.pathExtension == "app" && fm.fileExists(atPath: candidate.path) {
            return candidate.path
        }
    }

    let standardPaths = [
        NSString(string: "~/Applications/StealthSleep.app").expandingTildeInPath,
        "/Applications/StealthSleep.app"
    ]
    for path in standardPaths where fm.fileExists(atPath: path) {
        return path
    }
    return nil
}

private func ensureAppRunning() -> Bool {
    if SocketBridge.isAnotherInstanceRunning() {
        return true
    }

    guard let appPath = resolveAppBundlePath() else {
        fputs("Error: StealthSleep.app not found in ~/Applications or /Applications.\n", stderr)
        return false
    }

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    proc.arguments = ["-g", appPath]
    do {
        try proc.run()
        proc.waitUntilExit()
    } catch {
        fputs("Error: Failed to launch \(appPath): \(error)\n", stderr)
        return false
    }

    for _ in 0..<30 {
        if SocketBridge.isAnotherInstanceRunning() {
            return true
        }
        usleep(100_000)
    }
    return false
}

private func runClamshellSetup() -> Int32 {
    let user = NSUserName()
    print("""
    ⚠️  THERMAL WARNING — Optional Lid-Closed Clamshell Mode (Advanced)
    ------------------------------------------------------------------
    MacBooks (especially fanless MacBook Air) dissipate heat through the
    keyboard surface. Running sustained heavy workloads with the lid closed
    can cause elevated temperatures and thermal throttling.

    Built-in safety protections:
      • Active ONLY while connected to AC power (refuses battery mode)
      • Power Protect: unplugging AC immediately restores `disablesleep 0`
      • Crash Guard: even if killed with SIGKILL, reverts `disablesleep 0` in ~2s
      • Spawns a native CGVirtualDisplay so AI screenshots & input never drop

    This setup installs a least-privilege sudoers rule at:
      \(ClamshellController.sudoersPath)
    permitting ONLY these two exact commands without a password:
      \(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1
      \(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0

    Proceed at your own discretion? [y/N]:
    """, terminator: " ")

    guard let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
          answer == "y" || answer == "yes" else {
        print("Cancelled.")
        return 0
    }

    let tmpFile = "/tmp/stealth-sleep-sudoers-\(getpid()).tmp"
    let content = """
    # Managed by StealthSleep (least-privilege lid-closed mode)
    \(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 1
    \(user) ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0
    """

    do {
        try content.write(toFile: tmpFile, atomically: true, encoding: .utf8)
    } catch {
        fputs("Error: Could not write temporary file: \(error)\n", stderr)
        return 1
    }
    defer { try? FileManager.default.removeItem(atPath: tmpFile) }

    // Validate syntax with visudo BEFORE installing into /etc/sudoers.d
    let checkCmd = """
    set -e
    sudo /usr/sbin/visudo -cf "\(tmpFile)"
    sudo /usr/bin/install -o root -g wheel -m 0440 "\(tmpFile)" "\(ClamshellController.sudoersPath)"
    sudo /usr/sbin/visudo -cf "\(ClamshellController.sudoersPath)"
    """
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/sh")
    proc.arguments = ["-c", checkCmd]
    do {
        try proc.run()
        proc.waitUntilExit()
    } catch {
        fputs("Error: Setup failed: \(error)\n", stderr)
        return 1
    }

    if proc.terminationStatus == 0 {
        print("")
        print("Clamshell setup complete! You can now enable '⚠️ Allow Lid-Closed Mode' in the menu bar")
        print("or run `stealth-sleep lock --clamshell` while connected to AC power.")
        print("To remove anytime: `stealth-sleep clamshell-remove`")
        return 0
    } else {
        fputs("Error: sudo/visudo installation failed (exit \(proc.terminationStatus)).\n", stderr)
        return 1
    }
}

private func runClamshellRemove() -> Int32 {
    let cmd = """
    set -e
    sudo /usr/bin/pmset -a disablesleep 0
    sudo /bin/rm -f "\(ClamshellController.sudoersPath)"
    """
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/sh")
    proc.arguments = ["-c", cmd]
    do {
        try proc.run()
        proc.waitUntilExit()
    } catch {
        fputs("Error: Removal failed: \(error)\n", stderr)
        return 1
    }

    if proc.terminationStatus == 0 {
        print("Removed \(ClamshellController.sudoersPath) and ensured `disablesleep 0`.")
        return 0
    } else {
        fputs("Error: Removal failed (exit \(proc.terminationStatus)).\n", stderr)
        return 1
    }
}

private func runDoctor() -> Int32 {
    let hw = HardwareController.shared
    let cs = ClamshellController.shared
    let displayID = hw.primaryBuiltinDisplayID()
    let brightness = hw.getDisplayBrightness(displayID)
    let ambient = hw.getAmbientLightCompensation(displayID)
    let osVer = ProcessInfo.processInfo.operatingSystemVersionString
    #if arch(arm64)
    let arch = "arm64 (Apple Silicon)"
    #else
    let arch = "x86_64 (Intel)"
    #endif

    let appPath = resolveAppBundlePath() ?? "Not found"
    let appRunning = SocketBridge.isAnotherInstanceRunning()
    let screenCaptureOK = CGPreflightScreenCaptureAccess()

    var appAccessibilityTrusted: Bool? = nil
    if appRunning, let reply = SocketBridge.sendCommand("status"),
       let data = reply.data(using: .utf8),
       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
        appAccessibilityTrusted = json["accessibilityTrusted"] as? Bool
    }

    print("StealthSleep Doctor (v\(appVersion))")
    print("----------------------------------------")
    print("macOS:                 \(osVer)")
    print("Architecture:          \(arch)")
    print("User (OpenDirectory):  \(NSUserName())")
    print("Power Source:          \(cs.powerSourceDescription)")
    print("App Bundle:            \(appPath)")
    print("Menu Bar App Running:  \(appRunning ? "Yes" : "No")")
    print("Built-in Display:      \(hw.hasBuiltinDisplay ? "Yes (ID \(displayID))" : "No (Primary ID \(displayID))")")
    print("External Displays:     \(hw.externalDisplayCount)")
    print("Brightness Backend:    \(hw.brightnessBackendName)")
    if let b = brightness {
        print(String(format: "Current Brightness:    %.1f%% (%.4f)", b * 100.0, b))
    } else {
        print("Current Brightness:    Unavailable")
    }
    if let a = ambient {
        print("Auto-Brightness:       \(a ? "Enabled (auto-paused while locked)" : "Disabled")")
    }
    print("Keyboard Backlight:    \(hw.isKeyboardBacklightAvailable ? "Supported" : "Not detected (skipped safely)")")
    print("Speaker Mute (Audio):  \(hw.isAudioMuteAvailable ? "Supported (CoreAudio, \(hw.muteableOutputDeviceCount) output device(s))" : "Unavailable")")
    print("Virtual Display API:   \(cs.isVirtualDisplayAPIAvailable ? "Supported (CGVirtualDisplay)" : "Unavailable")")
    print("Clamshell (Lid-Closed):\(cs.isSudoersConfigured ? " Configured (AC only, heat warning applies)" : " Not configured (optional: `stealth-sleep clamshell-setup`)")")
    print("Screen Recording:      \(screenCaptureOK ? "Granted (ready for Computer Use)" : "Not granted for current terminal")")

    if let trusted = appAccessibilityTrusted {
        print("Accessibility (App):   \(trusted ? "Granted ✓ (full lock ready)" : "NOT GRANTED ⚠︎")")
        if !trusted {
            print("")
            print("Next step to enable password-protected full lock:")
            print("  1. Open System Settings → Privacy & Security → Accessibility")
            print("  2. Add & enable \(appPath)")
            print("  3. Quit & relaunch StealthSleep.app from Finder")
        }
    } else {
        print("Accessibility (App):   Unknown (run `stealth-sleep start` to check)")
    }

    if hw.externalDisplayCount > 0 {
        print("")
        print("Note: \(hw.externalDisplayCount) external display(s) detected.")
        print("      Hardware brightness blackout targets built-in & Apple displays.")
    }

    return hw.isBrightnessAPIAvailable ? 0 : 1
}

private func parseLockCLIOptions(from args: [String]) -> (timeout: Int?, muteOverride: Bool?, clamshellOverride: Bool?) {
    var timeout: Int? = nil
    var muteOverride: Bool? = nil
    var clamshellOverride: Bool? = nil
    var i = 1
    while i < args.count {
        let a = args[i]
        if a == "--mute" || a == "-m" {
            muteOverride = true
        } else if a == "--no-mute" {
            muteOverride = false
        } else if a == "--clamshell" {
            clamshellOverride = true
        } else if a == "--no-clamshell" {
            clamshellOverride = false
        } else if (a == "--timeout" || a == "-t"), i + 1 < args.count, let sec = Int(args[i + 1]) {
            timeout = sec
            i += 1
        } else if let sec = Int(a) {
            timeout = sec
        }
        i += 1
    }
    return (timeout, muteOverride, clamshellOverride)
}

private func buildIPCCommand(_ base: String, timeout: Int?, muteOverride: Bool?, clamshellOverride: Bool?) -> String {
    var parts = [base]
    if let sec = timeout {
        parts.append("timeout=\(sec)")
    }
    if let mute = muteOverride {
        parts.append("mute=\(mute ? "true" : "false")")
    }
    if let cs = clamshellOverride {
        parts.append("clamshell=\(cs ? "true" : "false")")
    }
    return parts.joined(separator: " ")
}

private func explainClamshellError(_ reply: String) {
    if reply.contains("ac_power_required") {
        fputs("Error: Lid-closed clamshell mode requires AC power (refused on battery for thermal safety).\n", stderr)
    } else if reply.contains("clamshell_setup_required") {
        fputs("Error: Lid-closed mode is not configured yet. Run `stealth-sleep clamshell-setup` first.\n", stderr)
    } else {
        fputs("Error: Could not engage lid-closed mode (\(reply)).\n", stderr)
    }
}

private func runCLI(args: [String]) -> Int32 {
    let cmd = args[0]

    switch cmd {
    case "help", "-h", "--help":
        printUsage()
        return 0

    case "--version", "-v", "version":
        print("StealthSleep \(appVersion)")
        return 0

    case "doctor":
        return runDoctor()

    case "clamshell-setup":
        return runClamshellSetup()

    case "clamshell-remove":
        return runClamshellRemove()

    case "start":
        if ensureAppRunning() {
            print("StealthSleep menu bar app is running.")
            return 0
        } else {
            fputs("Error: Could not verify StealthSleep app startup.\n", stderr)
            return 1
        }

    case "lock":
        let opts = parseLockCLIOptions(from: args)
        guard ensureAppRunning() else {
            return 1
        }

        let ipcCmd = buildIPCCommand("lock", timeout: opts.timeout, muteOverride: opts.muteOverride, clamshellOverride: opts.clamshellOverride)
        guard let reply = SocketBridge.sendCommand(ipcCmd) else {
            fputs("Error: Could not communicate with StealthSleep app.\n", stderr)
            return 1
        }

        if reply.hasPrefix("ok:locked") {
            let csNote = reply.contains(":clamshell") ? " [⚠️ Clamshell AC Mode Active]" : ""
            if let sec = opts.timeout {
                print("StealthSleep engaged\(csNote) (auto-restore in \(sec)s, or type macOS login password + Return).")
            } else {
                print("StealthSleep engaged\(csNote) (type macOS login password + Return to unlock).")
            }
            return 0
        } else if reply == "ok:already_locked" {
            print("StealthSleep is already active.")
            return 0
        } else if reply == "error:accessibility_required" {
            fputs("""
            Error: Accessibility permission is not granted (screen kept lit for safety).
            Enable StealthSleep in System Settings → Privacy & Security → Accessibility.
            Opening System Settings...
            \n
            """, stderr)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = ["x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]
            try? p.run()
            return 2
        } else if reply.hasPrefix("error:clamshell:") {
            explainClamshellError(reply)
            return 3
        } else {
            fputs("Error: \(reply)\n", stderr)
            return 1
        }

    case "dark":
        let opts = parseLockCLIOptions(from: args)
        guard ensureAppRunning() else {
            return 1
        }

        let ipcCmd = buildIPCCommand("dark", timeout: opts.timeout, muteOverride: opts.muteOverride, clamshellOverride: opts.clamshellOverride)
        guard let reply = SocketBridge.sendCommand(ipcCmd) else {
            fputs("Error: Could not communicate with StealthSleep app.\n", stderr)
            return 1
        }

        if reply.hasPrefix("ok:dark_only") {
            let csNote = reply.contains(":clamshell") ? " [⚠️ Clamshell AC Mode Active]" : ""
            if let sec = opts.timeout {
                print("Dark-only stealth mode engaged\(csNote) (auto-restore in \(sec)s, or press ⌃⌥U / `stealth-sleep unlock`).")
            } else {
                print("Dark-only stealth mode engaged\(csNote) (press ⌃⌥U or run `stealth-sleep unlock` to restore).")
            }
            return 0
        } else if reply == "ok:already_locked" {
            print("StealthSleep is already active.")
            return 0
        } else if reply.hasPrefix("error:clamshell:") {
            explainClamshellError(reply)
            return 3
        } else {
            fputs("Error: \(reply)\n", stderr)
            return 1
        }

    case "unlock":
        if let reply = SocketBridge.sendCommand("unlock") {
            print("Unlocked (\(reply)).")
            return 0
        } else {
            ClamshellController.shared.disengage(reason: "emergency")
            HardwareController.shared.emergencyRestoreDisplayBrightness()
            print("App was not running; ran emergency display & sleep restore.")
            return 0
        }

    case "status":
        if let reply = SocketBridge.sendCommand("status") {
            print(reply)
            return 0
        } else {
            let hw = HardwareController.shared
            let displayID = hw.primaryBuiltinDisplayID()
            let b = hw.getDisplayBrightness(displayID) ?? -1.0
            print("{\"appRunning\":false,\"brightnessBackend\":\"\(hw.brightnessBackendName)\",\"currentBrightness\":\(String(format: "%.4f", b)),\"locked\":false}")
            return 0
        }

    case "quit":
        if let reply = SocketBridge.sendCommand("quit") {
            print("Quit (\(reply)).")
            return 0
        } else {
            print("StealthSleep app is not running.")
            return 0
        }

    default:
        fputs("Unknown command: \(cmd)\n\n", stderr)
        printUsage()
        return 1
    }
}

// Entry Point
let cliArgs = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }

if !cliArgs.isEmpty && cliArgs[0] != "--app" {
    exit(runCLI(args: cliArgs))
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // Menu bar only (no Dock icon)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
