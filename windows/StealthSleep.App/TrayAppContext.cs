using System.Reflection;
using Microsoft.Win32;
using StealthSleep.Core;

namespace StealthSleep.App;

internal sealed class TrayAppContext : ApplicationContext
{
    private readonly StealthController _controller = new();
    private readonly PipeBridge _pipeBridge = new();
    private readonly HotKeyWindow _hotKeyWindow;
    private readonly NotifyIcon _trayIcon;
    private readonly SynchronizationContext _uiContext;

    private readonly ToolStripMenuItem _statusItem;
    private readonly ToolStripMenuItem _passwordStatusItem;
    private readonly ToolStripMenuItem _lockItem;
    private readonly ToolStripMenuItem _darkItem;
    private readonly ToolStripMenuItem _muteItem;
    private readonly ToolStripMenuItem _dimItem;
    private readonly ToolStripMenuItem _nudgeItem;
    private readonly ToolStripMenuItem _setPasswordItem;
    private readonly ToolStripMenuItem _shortcutItem;
    private readonly ToolStripMenuItem _startupItem;

    public TrayAppContext()
    {
        _uiContext = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();

        _statusItem = new ToolStripMenuItem { Enabled = false };
        _passwordStatusItem = new ToolStripMenuItem { Enabled = false };
        _lockItem = new ToolStripMenuItem("", null, (_, _) => TriggerLockFromUI());
        _darkItem = new ToolStripMenuItem(
            L10n.Text("Dark Mode Only (Ctrl+Alt+U to Unlock)", "ライト暗転のみ（Ctrl+Alt+U で解除）"),
            null,
            (_, _) => TriggerDarkFromUI());

        _muteItem = new ToolStripMenuItem(
            L10n.Text("Mute All Speakers While Locked", "偽装スリープ中は全スピーカーをミュート"),
            null,
            (_, _) => ToggleMuteSpeakers());

        _dimItem = new ToolStripMenuItem(
            L10n.Text("Dim Built-in Panel to 0% (WMI)", "内蔵液晶の輝度も 0% に下げる"),
            null,
            (_, _) => ToggleDimDisplay());

        _nudgeItem = new ToolStripMenuItem(
            L10n.Text("Force Brightness Re-sync (1%→0% Nudge)", "輝度 0% を定期強制再同期（WMI対策）"),
            null,
            (_, _) => ToggleBrightnessNudge());

        _setPasswordItem = new ToolStripMenuItem("", null, (_, _) => OpenPasswordDialog());
        _shortcutItem = new ToolStripMenuItem("", null, (_, _) => OpenShortcutDialog());
        _startupItem = new ToolStripMenuItem(
            L10n.Text("Launch at Windows Startup", "Windows 起動時に自動起動"),
            null,
            (_, _) => ToggleStartup());

        var quitItem = new ToolStripMenuItem(
            L10n.Text("Quit StealthSleep", "StealthSleep を終了"),
            null,
            (_, _) => ExitSafely());

        var menu = new ContextMenuStrip();
        menu.Opening += (_, _) => RefreshMenuUI();
        menu.Items.AddRange(new ToolStripItem[]
        {
            _statusItem,
            _passwordStatusItem,
            new ToolStripSeparator(),
            _lockItem,
            _darkItem,
            new ToolStripSeparator(),
            _muteItem,
            _dimItem,
            _nudgeItem,
            _setPasswordItem,
            _shortcutItem,
            _startupItem,
            new ToolStripSeparator(),
            quitItem
        });

        _trayIcon = new NotifyIcon
        {
            Icon = LoadEmbeddedIcon(),
            ContextMenuStrip = menu,
            Visible = true
        };
        _trayIcon.DoubleClick += (_, _) => TriggerLockFromUI();

        _controller.StateChanged += _ => _uiContext.Post(_ => RefreshMenuUI(), null);

        _hotKeyWindow = new HotKeyWindow(
            onLock: TriggerLockFromUI,
            onUnlockDark: () =>
            {
                if (_controller.Mode == StealthMode.DarkOnly)
                {
                    _controller.Unlock("hotkey_dark_unlock");
                }
            },
            onPowerEvent: eventName => _controller.OnPowerSettingEvent(eventName));
        _hotKeyWindow.ApplyLockShortcut(_controller.Config.LockShortcut);
        _hotKeyWindow.RegisterDarkUnlockShortcut();

        _pipeBridge.StartServer(HandleIpcCommand);

        SystemEvents.SessionEnding += OnSessionEnding;
        Application.ApplicationExit += (_, _) => Cleanup();

        RefreshMenuUI();
    }

    private static Icon LoadEmbeddedIcon()
    {
        try
        {
            Assembly asm = Assembly.GetExecutingAssembly();
            string? resName = asm.GetManifestResourceNames()
                .FirstOrDefault(n => n.EndsWith("AppIcon.ico", StringComparison.OrdinalIgnoreCase));
            if (resName is not null)
            {
                using Stream? stream = asm.GetManifestResourceStream(resName);
                if (stream is not null) return new Icon(stream);
            }
        }
        catch
        {
            // Fallback below
        }
        return SystemIcons.Shield;
    }

    private void RefreshMenuUI()
    {
        string shortcutStr = _controller.Config.LockShortcut.FormatDisplay();
        string shortcutHint = _controller.Config.LockShortcut.Enabled ? $" ({shortcutStr})" : "";

        _trayIcon.Text = $"StealthSleep{shortcutHint}";

        _statusItem.Text = _controller.Mode switch
        {
            StealthMode.FullLock => L10n.Text("Status: Locked (Password Protected)", "状態: 偽装スリープ中（パスワード保護）"),
            StealthMode.DarkOnly => L10n.Text("Status: Dark Only (Ctrl+Alt+U)", "状態: ライト暗転中（Ctrl+Alt+U で解除）"),
            _ => L10n.Text("Status: Idle", "状態: 待機中（通常）")
        };

        _passwordStatusItem.Text = _controller.HasPasswordConfigured
            ? L10n.Text("Unlock Password: Configured ✓", "解除パスワード: 設定済み ✓")
            : L10n.Text("Unlock Password: Not Set ⚠", "解除パスワード: 未設定 ⚠");

        _lockItem.Text = L10n.Text($"Start StealthSleep{shortcutHint}", $"偽装スリープ開始{shortcutHint}");
        _muteItem.Checked = _controller.Config.MuteSpeakersWhileLocked;
        _dimItem.Checked = _controller.Config.DimDisplayBrightness;
        _nudgeItem.Checked = _controller.Config.ForceBrightnessNudge;
        _nudgeItem.Enabled = _controller.Config.DimDisplayBrightness;
        _setPasswordItem.Text = _controller.HasPasswordConfigured
            ? L10n.Text("Change Unlock Password...", "解除パスワードを変更...")
            : L10n.Text("Set Unlock Password...", "解除パスワードを設定...");
        _shortcutItem.Text = L10n.Text($"Set Shortcut... [{shortcutStr}]", $"ショートカット設定... [{shortcutStr}]");
        _startupItem.Checked = StartupManager.IsEnabled();
    }

    private void TriggerLockFromUI()
    {
        if (!_controller.HasPasswordConfigured)
        {
            if (!OpenPasswordDialog())
            {
                return;
            }
        }

        LockOutcome outcome = _controller.Lock();
        ShowErrorIfNeeded(outcome);
    }

    private void TriggerDarkFromUI()
    {
        LockOutcome outcome = _controller.EngageDarkOnly();
        ShowErrorIfNeeded(outcome);
    }

    private static void ShowErrorIfNeeded(LockOutcome outcome)
    {
        switch (outcome.Kind)
        {
            case LockOutcomeKind.ExcludeFromCaptureUnsupported:
                MessageBox.Show(
                    L10n.Text(
                        "StealthSleep requires Windows 10 (2004 / build 19041) or Windows 11 for WDA_EXCLUDEFROMCAPTURE.\nYour screen was kept lit so AI screenshots are never blocked.",
                        "スクショ除外機能（WDA_EXCLUDEFROMCAPTURE）には Windows 10 (2004 以降) または Windows 11 が必要です。\n安全のため画面は暗くしていません。"),
                    "StealthSleep",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Warning);
                break;

            case LockOutcomeKind.HookInstallFailed:
                MessageBox.Show(
                    L10n.Text(
                        "Failed to install physical input guard hooks. Your screen was kept lit for safety.",
                        "物理入力ガードの開始に失敗しました。安全のため画面は暗くしていません。"),
                    "StealthSleep",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                break;

            case LockOutcomeKind.CurtainFailed:
                MessageBox.Show(
                    L10n.Text(
                        "Failed to apply capture-excluded blackout curtain. Your screen was kept lit for safety.",
                        "透過黒幕の適用に失敗しました。安全のため画面は暗くしていません。"),
                    "StealthSleep",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error);
                break;
        }
    }

    private void ToggleMuteSpeakers()
    {
        _controller.Config.MuteSpeakersWhileLocked = !_controller.Config.MuteSpeakersWhileLocked;
        _controller.SaveConfig();
        RefreshMenuUI();
    }

    private void ToggleDimDisplay()
    {
        _controller.Config.DimDisplayBrightness = !_controller.Config.DimDisplayBrightness;
        _controller.SaveConfig();
        RefreshMenuUI();
    }

    private void ToggleBrightnessNudge()
    {
        _controller.Config.ForceBrightnessNudge = !_controller.Config.ForceBrightnessNudge;
        _controller.SaveConfig();
        RefreshMenuUI();
    }

    private bool OpenPasswordDialog()
    {
        using var dialog = new PasswordSetupDialog(_controller.HasPasswordConfigured);
        if (dialog.ShowDialog() == DialogResult.OK)
        {
            _controller.SetPassword(dialog.EnteredPassword);
            RefreshMenuUI();
            return true;
        }
        return false;
    }

    private void OpenShortcutDialog()
    {
        // Pause active lock hotkey while recording
        _hotKeyWindow.ApplyLockShortcut(new ShortcutSettings { Enabled = false });
        using var dialog = new ShortcutRecorderDialog(_controller.Config.LockShortcut);
        if (dialog.ShowDialog() == DialogResult.OK)
        {
            _controller.Config.LockShortcut = dialog.ResultSettings;
            _controller.SaveConfig();
        }
        _hotKeyWindow.ApplyLockShortcut(_controller.Config.LockShortcut);
        RefreshMenuUI();
    }

    private void ToggleStartup()
    {
        bool target = !StartupManager.IsEnabled();
        StartupManager.SetEnabled(target);
        RefreshMenuUI();
    }

    private string HandleIpcCommand(string raw)
    {
        string result = "error:dispatch_failed";
        using var done = new ManualResetEventSlim(false);

        _uiContext.Post(_ =>
        {
            try
            {
                result = ExecuteIpcOnUiThread(raw);
            }
            catch (Exception ex)
            {
                result = $"error:{ex.GetType().Name}";
            }
            finally
            {
                done.Set();
            }
        }, null);

        done.Wait(TimeSpan.FromSeconds(3));
        return result;
    }

    private string ExecuteIpcOnUiThread(string raw)
    {
        string[] parts = raw.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length == 0) return "error:empty_command";

        string verb = parts[0].ToLowerInvariant();
        LockCommandOptions opts = CommandOptions.ParseIpcTokens(parts.AsSpan(1));

        switch (verb)
        {
            case "lock":
                LockOutcome lockRes = _controller.Lock(opts.TimeoutSeconds, opts.MuteOverride);
                return lockRes.Kind switch
                {
                    LockOutcomeKind.Locked => opts.TimeoutSeconds is int s ? $"ok:locked:timeout={s}" : "ok:locked",
                    LockOutcomeKind.AlreadyLocked => "ok:already_locked",
                    LockOutcomeKind.PasswordNotConfigured => "error:password_not_configured",
                    LockOutcomeKind.ExcludeFromCaptureUnsupported => "error:os_unsupported",
                    LockOutcomeKind.HookInstallFailed => "error:hook_failed",
                    _ => "error:curtain_failed"
                };

            case "dark":
                LockOutcome darkRes = _controller.EngageDarkOnly(opts.TimeoutSeconds, opts.MuteOverride);
                return darkRes.Kind switch
                {
                    LockOutcomeKind.Locked => opts.TimeoutSeconds is int s ? $"ok:dark_only:timeout={s}" : "ok:dark_only",
                    LockOutcomeKind.AlreadyLocked => "ok:already_locked",
                    LockOutcomeKind.ExcludeFromCaptureUnsupported => "error:os_unsupported",
                    _ => "error:curtain_failed"
                };

            case "unlock":
                _controller.Unlock("cli");
                return "ok:unlocked";

            case "reassert":
                return _controller.ReassertNow("cli_reassert");

            case "status":
                return _controller.BuildStatusJson();

            case "quit":
                _controller.Unlock("cli_quit");
                var timer = new System.Windows.Forms.Timer { Interval = 120 };
                timer.Tick += (_, _) =>
                {
                    timer.Stop();
                    ExitSafely();
                };
                timer.Start();
                return "ok:quitting";

            default:
                return $"error:unknown_command:{verb}";
        }
    }

    private void OnSessionEnding(object sender, SessionEndingEventArgs e)
    {
        _controller.Unlock("session_ending");
    }

    private void ExitSafely()
    {
        Cleanup();
        ExitThread();
    }

    private void Cleanup()
    {
        SystemEvents.SessionEnding -= OnSessionEnding;
        _pipeBridge.StopServer();
        _controller.Dispose();
        _hotKeyWindow.Dispose();
        _trayIcon.Visible = false;
        _trayIcon.Dispose();
    }
}
