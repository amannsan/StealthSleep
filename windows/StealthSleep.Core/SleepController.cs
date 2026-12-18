namespace StealthSleep.Core;

/// <summary>
/// Prevents Windows display sleep, screensaver, auto-lock, and system sleep
/// using SetThreadExecutionState with periodic heartbeats.
/// </summary>
public sealed class SleepController
{
    public bool IsActive { get; private set; }
    private DateTime _lastHeartbeatUtc = DateTime.MinValue;

    public bool IsOnACPower =>
        SystemInformation.PowerStatus.PowerLineStatus == PowerLineStatus.Online;

    public string PowerSourceDescription =>
        SystemInformation.PowerStatus.PowerLineStatus switch
        {
            PowerLineStatus.Online => "AC Power",
            PowerLineStatus.Offline => "Battery Power",
            _ => "Unknown"
        };

    public bool Engage()
    {
        uint res = Win32Api.SetThreadExecutionState(
            Win32Api.ES_CONTINUOUS | Win32Api.ES_SYSTEM_REQUIRED | Win32Api.ES_DISPLAY_REQUIRED);
        IsActive = res != 0;
        if (IsActive)
        {
            _lastHeartbeatUtc = DateTime.UtcNow;
        }
        return IsActive;
    }

    public void HeartbeatIfDue()
    {
        if (!IsActive) return;
        if ((DateTime.UtcNow - _lastHeartbeatUtc).TotalSeconds < 25) return;

        Win32Api.SetThreadExecutionState(
            Win32Api.ES_CONTINUOUS | Win32Api.ES_SYSTEM_REQUIRED | Win32Api.ES_DISPLAY_REQUIRED);
        _lastHeartbeatUtc = DateTime.UtcNow;
    }

    public void Release()
    {
        if (!IsActive) return;
        Win32Api.SetThreadExecutionState(Win32Api.ES_CONTINUOUS);
        IsActive = false;
    }
}
