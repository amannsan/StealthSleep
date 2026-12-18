using StealthSleep.Core;

namespace StealthSleep.App;

/// <summary>
/// Hidden message-only window that handles Win32 RegisterHotKey events.
/// </summary>
internal sealed class HotKeyWindow : NativeWindow, IDisposable
{
    private const int LockHotKeyId = 1;
    private const int UnlockDarkHotKeyId = 2;

    private readonly Action _onLock;
    private readonly Action _onUnlockDark;
    private bool _lockRegistered;
    private bool _unlockDarkRegistered;

    public HotKeyWindow(Action onLock, Action onUnlockDark)
    {
        _onLock = onLock;
        _onUnlockDark = onUnlockDark;
        CreateHandle(new CreateParams());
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

        // Ctrl + Alt + U unlocks dark_only mode only (never bypasses password-protected full_lock)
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
        base.WndProc(ref m);
    }

    public void Dispose()
    {
        if (Handle != IntPtr.Zero)
        {
            if (_lockRegistered) Win32Api.UnregisterHotKey(Handle, LockHotKeyId);
            if (_unlockDarkRegistered) Win32Api.UnregisterHotKey(Handle, UnlockDarkHotKeyId);
            DestroyHandle();
        }
    }
}
