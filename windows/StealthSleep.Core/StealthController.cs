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
/// Orchestrates blackout curtain (WDA_EXCLUDEFROMCAPTURE), laptop WMI brightness 0%,
/// physical HID input blocking (allowing AI synthetic events through), sleep prevention,
/// optional Core Audio speaker mute, and blind PBKDF2 password unlock.
/// </summary>
public sealed class StealthController : IDisposable
{
    public const string Version = "2.0.0";

    private const int MaxBufferLength = 128;
    private static readonly TimeSpan BufferIdleReset = TimeSpan.FromSeconds(20);

    private readonly ConfigStore _configStore;
    private readonly CurtainOverlayManager _curtain = new();
    private readonly InputHookManager _hooks = new();
    private readonly BrightnessController _brightness = new();
    private readonly AudioController _audio = new();
    private readonly SleepController _sleep = new();

    private readonly System.Windows.Forms.Timer _watchdogTimer;
    private System.Windows.Forms.Timer? _timeoutTimer;
    private SynchronizationContext? _uiContext;

    private readonly StringBuilder _passwordBuffer = new();
    private DateTime _lastKeyInputUtc = DateTime.MinValue;
    private bool _isVerifying;
    private string? _pendingCandidate;
    private DateTime? _timeoutDeadlineUtc;

    public AppConfig Config { get; private set; }
    public StealthMode Mode { get; private set; } = StealthMode.None;
    public bool IsLocked => Mode != StealthMode.None;
    public event Action<StealthMode>? StateChanged;

    public BrightnessController Brightness => _brightness;
    public AudioController Audio => _audio;
    public SleepController Sleep => _sleep;
    public CurtainOverlayManager Curtain => _curtain;

    public StealthController(ConfigStore? store = null)
    {
        _configStore = store ?? new ConfigStore();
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

        // Reload config in case CLI `set-password` updated it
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
            return new LockOutcome(LockOutcomeKind.HookInstallFailed);
        }

        if (!_curtain.ShowAll())
        {
            _hooks.Uninstall();
            return new LockOutcome(LockOutcomeKind.CurtainFailed);
        }

        EngageHardware(muteOverride ?? Config.MuteSpeakersWhileLocked);

        Mode = StealthMode.FullLock;
        _passwordBuffer.Clear();
        _pendingCandidate = null;
        _watchdogTimer.Interval = 1000;
        _watchdogTimer.Start();
        ConfigureTimeout(timeoutSeconds);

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
            return new LockOutcome(LockOutcomeKind.CurtainFailed);
        }

        EngageHardware(muteOverride ?? Config.MuteSpeakersWhileLocked);

        Mode = StealthMode.DarkOnly;
        _watchdogTimer.Interval = 500;
        _watchdogTimer.Start();
        ConfigureTimeout(timeoutSeconds);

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
            StateChanged?.Invoke(Mode);
        }
        else
        {
            _brightness.EmergencyRestore();
        }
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
        _curtain.ReinforceTopMost();
        _brightness.EnforceZeroIfDimmed();
        _audio.EnforceMuteIfActive();
        _sleep.HeartbeatIfDue();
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
            ["currentBrightnessPercent"] = _brightness.GetCurrentBrightness(),
            ["sleepPreventionActive"] = _sleep.IsActive,
            ["onACPower"] = _sleep.IsOnACPower,
            ["muteSpeakersOption"] = Config.MuteSpeakersWhileLocked,
            ["speakersMutedByStealth"] = _audio.IsEnforcingMute,
            ["shortcut"] = Config.LockShortcut.FormatDisplay(),
            ["remainingTimeoutSeconds"] = remaining,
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
