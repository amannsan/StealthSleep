using System.Text;
using System.Text.Json;

namespace StealthSleep.Core;

public enum StealthMode
{
    None,
    DarkOnly,
    FullLock
}

public enum LockOutcomeKind
{
    Locked,
    AlreadyLocked,
    PasswordNotConfigured,
    ExcludeFromCaptureUnsupported,
    HookInstallFailed,
    CurtainFailed
}

public readonly record struct LockOutcome(LockOutcomeKind Kind, int? TimeoutSeconds = null);

/// <summary>
/// Orchestrates blackout curtain (WDA_EXCLUDEFROMCAPTURE), laptop WMI + \\.\LCD brightness 0%
/// with periodic &amp; power-event Nudge re-assertion, physical HID input blocking (allowing AI
/// synthetic events through), sleep prevention, optional Core Audio speaker mute, and blind PBKDF2 unlock.
/// </summary>
public sealed class StealthController : IDisposable
{
    public const string Version = "2.0.1";

    private const int MaxBufferLength = 128;
    private static readonly TimeSpan BufferIdleReset = TimeSpan.FromSeconds(20);

    private readonly ConfigStore _configStore;
    private readonly StealthLogger _logger;
    private readonly CurtainOverlayManager _curtain = new();
    private readonly InputHookManager _hooks = new();
    private readonly BrightnessController _brightness;
    private readonly AudioController _audio = new();
    private readonly SleepController _sleep = new();

    private readonly System.Windows.Forms.Timer _watchdogTimer;
    private System.Windows.Forms.Timer? _timeoutTimer;
    private SynchronizationContext? _uiContext;

    private readonly StringBuilder _passwordBuffer = new();
    private DateTime _lastKeyInputUtc = DateTime.MinValue;
    private DateTime _lastPeriodicReassertUtc = DateTime.MinValue;
    private bool _isVerifying;
    private string? _pendingCandidate;
    private DateTime? _timeoutDeadlineUtc;

    public int PowerEventCount { get; private set; }
    public DateTime? LastPowerEventUtc { get; private set; }
    public string? LastPowerEventName { get; private set; }

    public AppConfig Config { get; private set; }
    public StealthMode Mode { get; private set; } = StealthMode.None;
    public bool IsLocked => Mode != StealthMode.None;
    public event Action<StealthMode>? StateChanged;

    public BrightnessController Brightness => _brightness;
    public AudioController Audio => _audio;
    public SleepController Sleep => _sleep;
    public CurtainOverlayManager Curtain => _curtain;
    public StealthLogger Logger => _logger;

    public StealthController(ConfigStore? store = null, StealthLogger? logger = null)
    {
        _configStore = store ?? new ConfigStore();
        _logger = logger ?? StealthLogger.Shared;
        _brightness = new BrightnessController(_logger);
        Config = _configStore.Load();

        _watchdogTimer = new System.Windows.Forms.Timer { Interval = 1000 };
        _watchdogTimer.Tick += (_, _) => OnWatchdogTick();
    }

    public bool HasPasswordConfigured => Config.Password is not null;

    public void SaveConfig() => _configStore.Save(Config);

    public void SetPassword(string newPassword)
    {
        Config.Password = PasswordVerifier.CreateRecord(newPassword);
        SaveConfig();
    }

    public LockOutcome Lock(int? timeoutSeconds = null, bool? muteOverride = null)
    {
        if (IsLocked)
        {
            return new LockOutcome(LockOutcomeKind.AlreadyLocked);
        }

        Config = _configStore.Load();

        if (!HasPasswordConfigured)
        {
            return new LockOutcome(LockOutcomeKind.PasswordNotConfigured);
        }

        if (!CurtainOverlayManager.IsExcludeFromCaptureSupportedByOS)
        {
            return new LockOutcome(LockOutcomeKind.ExcludeFromCaptureUnsupported);
        }

        _uiContext = SynchronizationContext.Current;

        // CRITICAL SAFETY: Install physical input hooks BEFORE showing the pitch-black curtain
        if (!_hooks.Install(HandlePhysicalKeyAction))
        {
            _logger.Error("Lock", "Failed to install WH_KEYBOARD_LL/WH_MOUSE_LL hooks; aborted.");
            return new LockOutcome(LockOutcomeKind.HookInstallFailed);
        }

        if (!_curtain.ShowAll())
        {
            _hooks.Uninstall();
            _logger.Error("Lock", "Failed to apply WDA_EXCLUDEFROMCAPTURE curtain; aborted.");
            return new LockOutcome(LockOutcomeKind.CurtainFailed);
        }

        bool mute = muteOverride ?? Config.MuteSpeakersWhileLocked;
        EngageHardware(mute);

        Mode = StealthMode.FullLock;
        _passwordBuffer.Clear();
        _pendingCandidate = null;
        _lastPeriodicReassertUtc = DateTime.UtcNow;
        PowerEventCount = 0;
        LastPowerEventUtc = null;
        LastPowerEventName = null;
        _watchdogTimer.Interval = 1000;
        _watchdogTimer.Start();
        ConfigureTimeout(timeoutSeconds);

        _logger.Info("Lock", $"Engaged full_lock (monitors={_curtain.MonitorCount}, dim={Config.DimDisplayBrightness}, nudge={Config.ForceBrightnessNudge}, interval={Config.BrightnessReassertIntervalSeconds}s, mute={mute}, timeout={timeoutSeconds?.ToString() ?? "none"})");
        StateChanged?.Invoke(Mode);
        return new LockOutcome(LockOutcomeKind.Locked, timeoutSeconds);
    }

    public LockOutcome EngageDarkOnly(int? timeoutSeconds = null, bool? muteOverride = null)
    {
        if (IsLocked)
        {
            return new LockOutcome(LockOutcomeKind.AlreadyLocked);
        }

        Config = _configStore.Load();

        if (!CurtainOverlayManager.IsExcludeFromCaptureSupportedByOS)
        {
            return new LockOutcome(LockOutcomeKind.ExcludeFromCaptureUnsupported);
        }

        if (!_curtain.ShowAll())
        {
            _logger.Error("DarkOnly", "Failed to apply WDA_EXCLUDEFROMCAPTURE curtain; aborted.");
            return new LockOutcome(LockOutcomeKind.CurtainFailed);
        }

        bool mute = muteOverride ?? Config.MuteSpeakersWhileLocked;
        EngageHardware(mute);

        Mode = StealthMode.DarkOnly;
        _lastPeriodicReassertUtc = DateTime.UtcNow;
        PowerEventCount = 0;
        LastPowerEventUtc = null;
        LastPowerEventName = null;
        _watchdogTimer.Interval = 500;
        _watchdogTimer.Start();
        ConfigureTimeout(timeoutSeconds);

        _logger.Info("DarkOnly", $"Engaged dark_only (monitors={_curtain.MonitorCount}, dim={Config.DimDisplayBrightness}, mute={mute}, timeout={timeoutSeconds?.ToString() ?? "none"})");
        StateChanged?.Invoke(Mode);
        return new LockOutcome(LockOutcomeKind.Locked, timeoutSeconds);
    }

    public void Unlock(string reason)
    {
        StopTimeout();
        _watchdogTimer.Stop();
        _hooks.Uninstall();
        _curtain.CloseAll();

        _passwordBuffer.Clear();
        _pendingCandidate = null;

        bool wasLocked = IsLocked;
        Mode = StealthMode.None;
        _timeoutDeadlineUtc = null;

        if (wasLocked)
        {
            _brightness.Restore();
            _audio.RestoreAll();
            _sleep.Release();
            _logger.Info("Unlock", $"Unlocked cleanly (reason={reason}, powerEventsSeen={PowerEventCount}, brightnessReasserts={_brightness.ReassertCount})");
            StateChanged?.Invoke(Mode);
        }
        else
        {
            _brightness.EmergencyRestore();
        }
    }

    /// <summary>
    /// Called immediately when Windows broadcasts WM_POWERBROADCAST (e.g. WUDFHost resetting
    /// the Balanced power scheme). Re-asserts curtain + brightness after short settle delays
    /// so we reliably win after the UMDF driver finishes touching panel PWM.
    /// </summary>
    public void OnPowerSettingEvent(string eventName)
    {
        if (!IsLocked) return;

        PowerEventCount++;
        LastPowerEventUtc = DateTime.UtcNow;
        LastPowerEventName = eventName;
        _logger.Warn("PowerEvent", $"Received {eventName} while locked (count={PowerEventCount}); scheduling brightness + curtain re-assertion.");

        _curtain.ReinforceTopMost();

        if (!Config.DimDisplayBrightness || !_brightness.IsDimmed)
        {
            return;
        }

        bool nudge = Config.ForceBrightnessNudge;
        // Two staggered re-assertions (300ms and 1500ms) to beat UMDF driver re-init races
        _ = Task.Run(async () =>
        {
            await Task.Delay(300).ConfigureAwait(false);
            if (!IsLocked) return;
            _brightness.ReassertZeroAsync($"power_event_300ms:{eventName}", forceNudge: nudge);

            await Task.Delay(1200).ConfigureAwait(false);
            if (!IsLocked) return;
            _brightness.ReassertZeroAsync($"power_event_1500ms:{eventName}", forceNudge: nudge);
        });
    }

    /// <summary>
    /// Immediately reinforces the blackout curtain and forces a synchronous brightness 0% re-sync.
    /// </summary>
    public string ReassertNow(string reason)
    {
        if (!IsLocked)
        {
            return "error:not_locked";
        }

        _curtain.ReinforceTopMost();
        _sleep.HeartbeatIfDue();
        _audio.EnforceMuteIfActive();

        BrightnessReassertReport? report = _brightness.IsDimmed
            ? _brightness.ReassertZeroSync(reason, forceNudge: Config.ForceBrightnessNudge)
            : null;

        _lastPeriodicReassertUtc = DateTime.UtcNow;

        if (report is null)
        {
            return "ok:reasserted:curtain_only";
        }

        return $"ok:reasserted:wmiBefore={report.WmiBefore?.ToString() ?? "na"},wmiOk={report.WmiApplied},ioctlOk={report.IoctlApplied},nudge={report.UsedNudge}";
    }

    private void EngageHardware(bool muteSpeakers)
    {
        _sleep.Engage();
        if (Config.DimDisplayBrightness)
        {
            _brightness.DimToZeroAndSave();
        }
        if (muteSpeakers)
        {
            _audio.EngageMuteAll();
        }
    }

    private void OnWatchdogTick()
    {
        if (!IsLocked) return;

        // Keep UI thread ultra-fast (zero synchronous WMI RPCs on the hook thread!)
        _curtain.ReinforceTopMost();
        _audio.EnforceMuteIfActive();
        _sleep.HeartbeatIfDue();

        if (Config.DimDisplayBrightness && _brightness.IsDimmed)
        {
            int intervalSec = Math.Clamp(Config.BrightnessReassertIntervalSeconds, 10, 600);
            if ((DateTime.UtcNow - _lastPeriodicReassertUtc).TotalSeconds >= intervalSec)
            {
                _lastPeriodicReassertUtc = DateTime.UtcNow;
                _brightness.ReassertZeroAsync("periodic", forceNudge: Config.ForceBrightnessNudge);
            }
        }
    }

    private void ConfigureTimeout(int? seconds)
    {
        StopTimeout();
        if (seconds is int sec && sec > 0)
        {
            _timeoutDeadlineUtc = DateTime.UtcNow.AddSeconds(sec);
            _timeoutTimer = new System.Windows.Forms.Timer { Interval = sec * 1000 };
            _timeoutTimer.Tick += (_, _) => Unlock("timeout");
            _timeoutTimer.Start();
        }
        else
        {
            _timeoutDeadlineUtc = null;
        }
    }

    private void StopTimeout()
    {
        if (_timeoutTimer is not null)
        {
            _timeoutTimer.Stop();
            _timeoutTimer.Dispose();
            _timeoutTimer = null;
        }
    }

    private void HandlePhysicalKeyAction(KeyAction action)
    {
        DateTime now = DateTime.UtcNow;
        if (_lastKeyInputUtc != DateTime.MinValue && (now - _lastKeyInputUtc) > BufferIdleReset)
        {
            _passwordBuffer.Clear();
        }
        _lastKeyInputUtc = now;

        switch (action.Kind)
        {
            case KeyActionKind.Submit:
                if (_passwordBuffer.Length == 0) return;
                string candidate = _passwordBuffer.ToString();
                _passwordBuffer.Clear();
                EnqueueVerification(candidate);
                break;

            case KeyActionKind.Backspace:
                if (_passwordBuffer.Length > 0)
                {
                    _passwordBuffer.Length -= 1;
                }
                break;

            case KeyActionKind.Clear:
                _passwordBuffer.Clear();
                break;

            case KeyActionKind.Character:
                if (_passwordBuffer.Length + action.Text.Length <= MaxBufferLength)
                {
                    _passwordBuffer.Append(action.Text);
                }
                break;
        }
    }

    private void EnqueueVerification(string candidate)
    {
        if (_isVerifying)
        {
            _pendingCandidate = candidate;
            return;
        }
        RunVerificationAsync(candidate);
    }

    private void RunVerificationAsync(string candidate)
    {
        _isVerifying = true;
        PasswordRecord? record = Config.Password;

        _ = Task.Run(() =>
        {
            bool ok = PasswordVerifier.Verify(candidate, record);
            void finish()
            {
                _isVerifying = false;
                if (ok && IsLocked)
                {
                    _pendingCandidate = null;
                    Unlock("password");
                    return;
                }

                if (_pendingCandidate is string next && IsLocked)
                {
                    _pendingCandidate = null;
                    RunVerificationAsync(next);
                }
            }

            if (_uiContext is not null)
            {
                _uiContext.Post(_ => finish(), null);
            }
            else
            {
                finish();
            }
        });
    }

    public string BuildStatusJson()
    {
        int remaining = _timeoutDeadlineUtc is DateTime deadline
            ? Math.Max(0, (int)Math.Ceiling((deadline - DateTime.UtcNow).TotalSeconds))
            : -1;

        var payload = new Dictionary<string, object?>
        {
            ["version"] = Version,
            ["platform"] = "windows",
            ["locked"] = IsLocked,
            ["mode"] = Mode switch
            {
                StealthMode.FullLock => "full_lock",
                StealthMode.DarkOnly => "dark_only",
                _ => "none"
            },
            ["passwordConfigured"] = HasPasswordConfigured,
            ["excludeFromCaptureSupported"] = CurtainOverlayManager.IsExcludeFromCaptureSupportedByOS,
            ["monitorCount"] = _curtain.MonitorCount,
            ["currentBrightnessPercent"] = _brightness.LastObservedWmiBrightness ?? _brightness.GetCurrentBrightness(),
            ["forceBrightnessNudge"] = Config.ForceBrightnessNudge,
            ["brightnessReassertIntervalSeconds"] = Config.BrightnessReassertIntervalSeconds,
            ["brightnessReassertCount"] = _brightness.ReassertCount,
            ["lastBrightnessReassertUtc"] = _brightness.LastReassertUtc?.ToString("O"),
            ["powerEventCount"] = PowerEventCount,
            ["lastPowerEventUtc"] = LastPowerEventUtc?.ToString("O"),
            ["lastPowerEventName"] = LastPowerEventName,
            ["sleepPreventionActive"] = _sleep.IsActive,
            ["onACPower"] = _sleep.IsOnACPower,
            ["muteSpeakersOption"] = Config.MuteSpeakersWhileLocked,
            ["speakersMutedByStealth"] = _audio.IsEnforcingMute,
            ["shortcut"] = Config.LockShortcut.FormatDisplay(),
            ["remainingTimeoutSeconds"] = remaining,
            ["logPath"] = _logger.LogPath,
            ["pid"] = Environment.ProcessId
        };

        return JsonSerializer.Serialize(payload);
    }

    public void Dispose()
    {
        Unlock("dispose");
        _watchdogTimer.Dispose();
        _curtain.Dispose();
        _hooks.Dispose();
    }
}
