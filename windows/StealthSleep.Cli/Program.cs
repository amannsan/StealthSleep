using System.Diagnostics;
using System.Text;
using StealthSleep.Core;

namespace StealthSleep.Cli;

internal static class Program
{
    private static int Main(string[] args)
    {
        if (args.Length == 0)
        {
            PrintUsage();
            return 0;
        }

        string cmd = args[0].ToLowerInvariant();
        return cmd switch
        {
            "help" or "-h" or "--help" => PrintUsageAndExit(),
            "--version" or "-v" or "version" => PrintVersion(),
            "doctor" => RunDoctor(),
            "set-password" => RunSetPassword(),
            "start" => RunStart(),
            "lock" => RunLockOrDark("lock", args),
            "dark" => RunLockOrDark("dark", args),
            "unlock" => RunUnlock(),
            "reassert" => RunReassert(),
            "logs" => RunLogs(args),
            "status" => RunStatus(),
            "quit" => RunQuit(),
            _ => UnknownCommand(args[0])
        };
    }

    private static int PrintUsageAndExit()
    {
        PrintUsage();
        return 0;
    }

    private static void PrintUsage()
    {
        Console.WriteLine($"""
            StealthSleep {StealthController.Version} (Windows) - Zero-interference Fake Sleep for AI Computer Use

            Usage:
              stealth-sleep lock [--mute|--no-mute] [--timeout <sec>]
                                                Start password-protected fake sleep across all monitors
              stealth-sleep dark [--mute|--no-mute] [--timeout <sec>]
                                                Darken screen & prevent sleep without input blocking
              stealth-sleep unlock              Immediately unlock & restore brightness/audio (SSH safe)
              stealth-sleep reassert            Force immediate curtain + brightness 0% re-sync while locked
              stealth-sleep logs [lines]        Print recent diagnostic logs (power events, brightness drift)
              stealth-sleep set-password        Set or change your unlock password (stored as PBKDF2 hash)
              stealth-sleep status              Print live state, mode, brightness & mute as JSON
              stealth-sleep doctor              Check WDA_EXCLUDEFROMCAPTURE, WMI brightness, Core Audio & config
              stealth-sleep start               Launch the StealthSleep tray app
              stealth-sleep quit                Safely unlock and quit the tray app
              stealth-sleep --version           Print version
              stealth-sleep help                Show this help

            Global Shortcuts (customizable from tray icon):
              Ctrl + Alt + L (default)          Start full StealthSleep lock
              Ctrl + Alt + U                    Unlock `dark` mode only (never bypasses password lock)

            Unlocking full lock:
              Type your configured password blindly and press Enter.
              (Works even while Japanese/CJK IME is active; Esc clears buffer, Backspace removes 1 char)
            """);
    }

    private static int PrintVersion()
    {
        Console.WriteLine($"StealthSleep {StealthController.Version} (Windows)");
        return 0;
    }

    private static int UnknownCommand(string cmd)
    {
        Console.Error.WriteLine($"Unknown command: {cmd}\n");
        PrintUsage();
        return 1;
    }

    private static string? ResolveTrayExePath()
    {
        string baseDir = AppContext.BaseDirectory;
        string sibling = Path.Combine(baseDir, "StealthSleep.exe");
        if (File.Exists(sibling)) return sibling;

        string localApps = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "StealthSleep",
            "StealthSleep.exe");
        if (File.Exists(localApps)) return localApps;

        return null;
    }

    private static bool EnsureTrayAppRunning()
    {
        if (PipeBridge.IsAnotherInstanceRunning())
        {
            return true;
        }

        string? exePath = ResolveTrayExePath();
        if (exePath is null)
        {
            Console.Error.WriteLine("Error: StealthSleep.exe not found next to stealth-sleep.exe.");
            return false;
        }

        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = exePath,
                UseShellExecute = true
            });
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"Error: Failed to launch StealthSleep.exe: {ex.Message}");
            return false;
        }

        for (int i = 0; i < 30; i++)
        {
            if (PipeBridge.IsAnotherInstanceRunning())
            {
                return true;
            }
            Thread.Sleep(100);
        }

        return false;
    }

    private static int RunStart()
    {
        if (EnsureTrayAppRunning())
        {
            Console.WriteLine("StealthSleep tray app is running.");
            return 0;
        }
        Console.Error.WriteLine("Error: Could not verify StealthSleep tray app startup.");
        return 1;
    }

    private static int RunLockOrDark(string verb, string[] args)
    {
        LockCommandOptions opts = CommandOptions.ParseCli(args, startIndex: 1);
        if (!EnsureTrayAppRunning())
        {
            return 1;
        }

        string ipcCmd = CommandOptions.BuildIpcCommand(verb, opts);
        string? reply = PipeBridge.SendCommand(ipcCmd);
        if (reply is null)
        {
            Console.Error.WriteLine("Error: Could not communicate with StealthSleep tray app.");
            return 1;
        }

        if (reply.StartsWith("ok:locked", StringComparison.Ordinal))
        {
            Console.WriteLine(opts.TimeoutSeconds is int sec
                ? $"StealthSleep engaged (auto-restore in {sec}s, or type your password + Enter)."
                : "StealthSleep engaged (type your password + Enter to unlock).");
            return 0;
        }

        if (reply.StartsWith("ok:dark_only", StringComparison.Ordinal))
        {
            Console.WriteLine(opts.TimeoutSeconds is int sec
                ? $"Dark-only stealth mode engaged (auto-restore in {sec}s, or press Ctrl+Alt+U / `stealth-sleep unlock`)."
                : "Dark-only stealth mode engaged (press Ctrl+Alt+U or run `stealth-sleep unlock` to restore).");
            return 0;
        }

        if (reply == "ok:already_locked")
        {
            Console.WriteLine("StealthSleep is already active.");
            return 0;
        }

        if (reply == "error:password_not_configured")
        {
            Console.Error.WriteLine("Error: Unlock password is not configured yet (screen kept lit for safety).");
            Console.Error.WriteLine("Run `stealth-sleep set-password` or set one from the StealthSleep tray icon.");
            return 2;
        }

        Console.Error.WriteLine($"Error: {reply}");
        return 1;
    }

    private static int RunUnlock()
    {
        string? reply = PipeBridge.SendCommand("unlock");
        if (reply is not null)
        {
            Console.WriteLine($"Unlocked ({reply}).");
            return 0;
        }

        var brightness = new BrightnessController();
        brightness.EmergencyRestore();
        Console.WriteLine("Tray app was not running; ran emergency brightness restore.");
        return 0;
    }

    private static int RunReassert()
    {
        string? reply = PipeBridge.SendCommand("reassert", timeoutMs: 5000);
        if (reply is null)
        {
            Console.Error.WriteLine("Error: StealthSleep tray app is not running.");
            return 1;
        }
        Console.WriteLine(reply);
        return reply.StartsWith("ok:", StringComparison.Ordinal) ? 0 : 1;
    }

    private static int RunLogs(string[] args)
    {
        int lines = 60;
        if (args.Length >= 2 && int.TryParse(args[1], out int parsed) && parsed > 0)
        {
            lines = parsed;
        }
        Console.WriteLine(StealthLogger.Shared.ReadTail(lines));
        return 0;
    }

    private static int RunStatus()
    {
        string? reply = PipeBridge.SendCommand("status");
        if (reply is not null)
        {
            Console.WriteLine(reply);
            return 0;
        }

        var brightness = new BrightnessController();
        byte? cur = brightness.GetCurrentBrightness();
        string bStr = cur is byte val ? val.ToString() : "null";
        Console.WriteLine($"{{\"appRunning\":false,\"locked\":false,\"platform\":\"windows\",\"currentBrightnessPercent\":{bStr}}}");
        return 0;
    }

    private static int RunQuit()
    {
        string? reply = PipeBridge.SendCommand("quit");
        Console.WriteLine(reply is not null ? $"Quit ({reply})." : "StealthSleep tray app is not running.");
        return 0;
    }

    private static int RunSetPassword()
    {
        Console.Write("Enter new StealthSleep unlock password: ");
        string first = ReadMaskedLine();
        Console.WriteLine();

        if (string.IsNullOrEmpty(first))
        {
            Console.Error.WriteLine("Cancelled: password cannot be empty.");
            return 1;
        }

        Console.Write("Confirm unlock password: ");
        string second = ReadMaskedLine();
        Console.WriteLine();

        if (first != second)
        {
            Console.Error.WriteLine("Error: passwords do not match.");
            return 1;
        }

        var store = new ConfigStore();
        AppConfig cfg = store.Load();
        cfg.Password = PasswordVerifier.CreateRecord(first);
        store.Save(cfg);

        Console.WriteLine($"Password saved securely (PBKDF2-SHA256) to {store.FilePath}");
        return 0;
    }

    private static string ReadMaskedLine()
    {
        var sb = new StringBuilder();
        while (true)
        {
            ConsoleKeyInfo key = Console.ReadKey(intercept: true);
            if (key.Key == ConsoleKey.Enter)
            {
                break;
            }
            if (key.Key == ConsoleKey.Backspace)
            {
                if (sb.Length > 0) sb.Length -= 1;
                continue;
            }
            if (!char.IsControl(key.KeyChar))
            {
                sb.Append(key.KeyChar);
            }
        }
        return sb.ToString();
    }

    private static int RunDoctor()
    {
        var store = new ConfigStore();
        AppConfig cfg = store.Load();
        var brightness = new BrightnessController();
        var audio = new AudioController();
        var sleep = new SleepController();

        bool excludeOk = CurtainOverlayManager.IsExcludeFromCaptureSupportedByOS;
        bool running = PipeBridge.IsAnotherInstanceRunning();
        byte? curBrightness = brightness.GetCurrentBrightness();

        bool hasIoctl = brightness.TryQueryLcdIoctl(out byte ioctlAc, out byte ioctlDc);

        Console.WriteLine($"StealthSleep Doctor (Windows v{StealthController.Version})");
        Console.WriteLine("--------------------------------------------------");
        Console.WriteLine($"OS Version:            {Environment.OSVersion}");
        Console.WriteLine($"Architecture:          {System.Runtime.InteropServices.RuntimeInformation.OSArchitecture}");
        Console.WriteLine($"Power Source:          {sleep.PowerSourceDescription}");
        Console.WriteLine($"Config Path:           {store.FilePath}");
        Console.WriteLine($"Log Path:              {StealthLogger.Shared.LogPath}");
        Console.WriteLine($"Tray App Path:         {ResolveTrayExePath() ?? "Not found"}");
        Console.WriteLine($"Tray App Running:      {(running ? "Yes" : "No")}");
        Console.WriteLine($"Connected Monitors:    {Screen.AllScreens.Length}");
        Console.WriteLine($"Capture Exclusion API: {(excludeOk ? "Supported (WDA_EXCLUDEFROMCAPTURE)" : "UNSUPPORTED (Requires Win10 2004+ / Win11)")}");
        Console.WriteLine($"Laptop WMI Brightness: {(curBrightness is byte b ? $"Supported ({b}%)" : "Not exposed (curtain-only mode works fine)")}");
        Console.WriteLine($"Direct \\\\.\\LCD IOCTL:  {(hasIoctl ? $"Supported (AC={ioctlAc}%, DC={ioctlDc}%)" : "Unavailable / requires higher privilege (WMI used)")}");
        Console.WriteLine($"Brightness Re-sync:    Nudge={(cfg.ForceBrightnessNudge ? "ON" : "OFF")}, Interval={cfg.BrightnessReassertIntervalSeconds}s");
        Console.WriteLine($"Speaker Mute (Audio):  {(audio.IsSupported ? $"Supported (Core Audio, {audio.ActiveOutputDeviceCount} active output(s))" : "No active audio output detected")}");
        Console.WriteLine($"Unlock Password:       {(cfg.Password is not null ? "Configured ✓" : "Not set (run `stealth-sleep set-password`)")}");
        Console.WriteLine($"Launch Shortcut:       {cfg.LockShortcut.FormatDisplay()}");
        Console.WriteLine($"Mute While Locked:     {(cfg.MuteSpeakersWhileLocked ? "Enabled" : "Disabled")}");

        return excludeOk ? 0 : 1;
    }
}
