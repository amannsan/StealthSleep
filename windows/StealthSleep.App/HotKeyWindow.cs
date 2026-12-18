using System.Runtime.InteropServices;
using StealthSleep.Core;

namespace StealthSleep.App;

/// <summary>
/// Hidden message window that handles both Win32 RegisterHotKey events and
/// real-time WM_POWERBROADCAST notifications (catching WUDFHost power-scheme resets).
/// </summary>
internal sealed class HotKeyWindow : NativeWindow, IDisposable
{
    private const int LockHotKeyId = 1;
    private const int UnlockDarkHotKeyId = 2;

    private readonly Action _onLock;
    private readonly Action _onUnlockDark;
    private readonly Action<string> _onPowerEvent;
    private readonly List<IntPtr> _powerNotifyHandles = new();

    private bool _lockRegistered;
    private bool _unlockDarkRegistered;

    public HotKeyWindow(Action onLock, Action onUnlockDark, Action<string> onPowerEvent)
    {
        _onLock = onLock;
        _onUnlockDark = onUnlockDark;
        _onPowerEvent = onPowerEvent;
        CreateHandle(new CreateParams());
        RegisterPowerNotifications();
    }

    private void RegisterPowerNotifications()
    {
        Guid[] guids =
        {
            Win32Api.GUID_POWERSCHEME_PERSONALITY,
            Win32Api.GUID_ACDC_POWER_SOURCE,
            Win32Api.GUID_CONSOLE_DISPLAY_STATE,
            Win32Api.GUID_SESSION_DISPLAY_STATUS
        };

        foreach (Guid g in guids)
        {
            Guid copy = g;
            IntPtr h = Win32Api.RegisterPowerSettingNotification(Handle, ref copy, Win32Api.DEVICE_NOTIFY_WINDOW_HANDLE);
            if (h != IntPtr.Zero)
            {
                _powerNotifyHandles.Add(h);
            }
        }
    }

    public bool ApplyLockShortcut(ShortcutSettings settings)
    {
        if (_lockRegistered)
        {
            Win32Api.UnregisterHotKey(Handle, LockHotKeyId);
            _lockRegistered = false;
        }

        if (!settings.Enabled)
        {
            return true;
        }

        _lockRegistered = Win32Api.RegisterHotKey(
            Handle,
            LockHotKeyId,
            settings.Modifiers | Win32Api.MOD_NOREPEAT,
            settings.VirtualKey);
        return _lockRegistered;
    }

    public void RegisterDarkUnlockShortcut()
    {
        if (_unlockDarkRegistered)
        {
            Win32Api.UnregisterHotKey(Handle, UnlockDarkHotKeyId);
            _unlockDarkRegistered = false;
        }

        _unlockDarkRegistered = Win32Api.RegisterHotKey(
            Handle,
            UnlockDarkHotKeyId,
            Win32Api.MOD_CONTROL | Win32Api.MOD_ALT | Win32Api.MOD_NOREPEAT,
            (uint)Keys.U);
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == Win32Api.WM_HOTKEY)
        {
            int id = m.WParam.ToInt32();
            if (id == LockHotKeyId)
            {
                _onLock();
                return;
            }
            if (id == UnlockDarkHotKeyId)
            {
                _onUnlockDark();
                return;
            }
        }
        else if (m.Msg == Win32Api.WM_POWERBROADCAST)
        {
            int eventType = m.WParam.ToInt32();
            if (eventType == Win32Api.PBT_POWERSETTINGCHANGE && m.LParam != IntPtr.Zero)
            {
                var setting = Marshal.PtrToStructure<Win32Api.PowerBroadcastSetting>(m.LParam);
                string label = DescribePowerGuid(setting.PowerSetting);
                _onPowerEvent($"PBT_POWERSETTINGCHANGE({label}, data={setting.Data})");
            }
            else if (eventType == Win32Api.PBT_APMPOWERSTATUSCHANGE)
            {
                _onPowerEvent("PBT_APMPOWERSTATUSCHANGE");
            }
            else if (eventType == Win32Api.PBT_APMRESUMEAUTOMATIC)
            {
                _onPowerEvent("PBT_APMRESUMEAUTOMATIC");
            }
        }

        base.WndProc(ref m);
    }

    private static string DescribePowerGuid(Guid g)
    {
        if (g == Win32Api.GUID_POWERSCHEME_PERSONALITY) return "PowerSchemePersonality";
        if (g == Win32Api.GUID_ACDC_POWER_SOURCE) return "AcDcPowerSource";
        if (g == Win32Api.GUID_CONSOLE_DISPLAY_STATE) return "ConsoleDisplayState";
        if (g == Win32Api.GUID_SESSION_DISPLAY_STATUS) return "SessionDisplayStatus";
        return g.ToString();
    }

    public void Dispose()
    {
        foreach (IntPtr h in _powerNotifyHandles)
        {
            Win32Api.UnregisterPowerSettingNotification(h);
        }
        _powerNotifyHandles.Clear();

        if (Handle != IntPtr.Zero)
        {
            if (_lockRegistered) Win32Api.UnregisterHotKey(Handle, LockHotKeyId);
            if (_unlockDarkRegistered) Win32Api.UnregisterHotKey(Handle, UnlockDarkHotKeyId);
            DestroyHandle();
        }
    }
}
