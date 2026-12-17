import AppKit
import CoreGraphics
import Foundation

private let appVersion = "1.1.0"

private func printUsage() {
    print("""
    StealthSleep \(appVersion) - Zero-interference Fake Sleep for macOS AI Computer Use

    Usage:
      stealth-sleep lock [--mute|--no-mute] [--timeout <sec>]
                                            Start password-protected fake sleep
      stealth-sleep dark [--mute|--no-mute] [--timeout <sec>]
                                            Darken screen & prevent sleep without Accessibility
      stealth-sleep unlock                  Immediately unlock & restore brightness/audio (SSH safe)
      stealth-sleep status                  Print current state, permissions, brightness & mute as JSON
      stealth-sleep doctor                  Check display API, audio mute API, and permissions
      stealth-sleep start                   Launch the menu bar app
      stealth-sleep quit                    Safely unlock and quit the menu bar app
      stealth-sleep --version               Print version
      stealth-sleep help                    Show this help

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

private func runDoctor() -> Int32 {
    let hw = HardwareController.shared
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

private func parseLockCLIOptions(from args: [String]) -> (timeout: Int?, muteOverride: Bool?) {
    var timeout: Int? = nil
    var muteOverride: Bool? = nil
    var i = 1
    while i < args.count {
        let a = args[i]
        if a == "--mute" || a == "-m" {
            muteOverride = true
        } else if a == "--no-mute" {
            muteOverride = false
        } else if (a == "--timeout" || a == "-t"), i + 1 < args.count, let sec = Int(args[i + 1]) {
            timeout = sec
            i += 1
        } else if let sec = Int(a) {
            timeout = sec
        }
        i += 1
    }
    return (timeout, muteOverride)
}

private func buildIPCCommand(_ base: String, timeout: Int?, muteOverride: Bool?) -> String {
    var parts = [base]
    if let sec = timeout {
        parts.append("timeout=\(sec)")
    }
    if let mute = muteOverride {
        parts.append("mute=\(mute ? "true" : "false")")
    }
    return parts.joined(separator: " ")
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

        let ipcCmd = buildIPCCommand("lock", timeout: opts.timeout, muteOverride: opts.muteOverride)
        guard let reply = SocketBridge.sendCommand(ipcCmd) else {
            fputs("Error: Could not communicate with StealthSleep app.\n", stderr)
            return 1
        }

        if reply.hasPrefix("ok:locked") {
            if let sec = opts.timeout {
                print("StealthSleep engaged (auto-restore in \(sec)s, or type macOS login password + Return).")
            } else {
                print("StealthSleep engaged (type macOS login password + Return to unlock).")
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
        } else {
            fputs("Error: \(reply)\n", stderr)
            return 1
        }

    case "dark":
        let opts = parseLockCLIOptions(from: args)
        guard ensureAppRunning() else {
            return 1
        }

        let ipcCmd = buildIPCCommand("dark", timeout: opts.timeout, muteOverride: opts.muteOverride)
        guard let reply = SocketBridge.sendCommand(ipcCmd) else {
            fputs("Error: Could not communicate with StealthSleep app.\n", stderr)
            return 1
        }

        if reply.hasPrefix("ok:dark_only") {
            if let sec = opts.timeout {
                print("Dark-only stealth mode engaged (auto-restore in \(sec)s, or press ⌃⌥U / `stealth-sleep unlock`).")
            } else {
                print("Dark-only stealth mode engaged (press ⌃⌥U or run `stealth-sleep unlock` to restore).")
            }
            return 0
        } else if reply == "ok:already_locked" {
            print("StealthSleep is already active.")
            return 0
        } else {
            fputs("Error: \(reply)\n", stderr)
            return 1
        }

    case "unlock":
        if let reply = SocketBridge.sendCommand("unlock") {
            print("Unlocked (\(reply)).")
            return 0
        } else {
            HardwareController.shared.emergencyRestoreDisplayBrightness()
            print("App was not running; ran emergency display brightness restore.")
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
