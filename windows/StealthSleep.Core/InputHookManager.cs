using System.Diagnostics;
using System.Runtime.InteropServices;

namespace StealthSleep.Core;

/// <summary>
/// Installs WH_KEYBOARD_LL and WH_MOUSE_LL hooks that:
/// - Pass ALL programmatic/AI synthetic events (LLKHF_INJECTED / LLMHF_INJECTED) straight through untouched.
/// - Drop ALL physical hardware input (keyboard, touchpad, mouse, wheel) so stray touches never disrupt AI.
/// - Capture physical keyDown events into a blind password callback (tracking Shift/Ctrl/Alt locally).
/// </summary>
public sealed class InputHookManager : IDisposable
{
    private const uint VkLShift = 0xA0;
    private const uint VkRShift = 0xA1;
    private const uint VkShift = 0x10;
    private const uint VkLControl = 0xA2;
    private const uint VkRControl = 0xA3;
    private const uint VkControl = 0x11;
    private const uint VkLAlt = 0xA4;
    private const uint VkRAlt = 0xA5;
    private const uint VkAlt = 0x12;
    private const uint VkLWin = 0x5B;
    private const uint VkRWin = 0x5C;

    private IntPtr _keyboardHook = IntPtr.Zero;
    private IntPtr _mouseHook = IntPtr.Zero;

    // Keep strong references to delegates so GC never collects hook callbacks
    private readonly Win32Api.LowLevelHookProc _keyboardProc;
    private readonly Win32Api.LowLevelHookProc _mouseProc;

    private Action<KeyAction>? _onPhysicalKeyAction;
    private DateTime _installedAtUtc;

    private bool _lShift, _rShift;
    private bool _lCtrl, _rCtrl;
    private bool _lAlt, _rAlt;
    private bool _lWin, _rWin;

    public bool IsInstalled => _keyboardHook != IntPtr.Zero && _mouseHook != IntPtr.Zero;

    public InputHookManager()
    {
        _keyboardProc = KeyboardCallback;
        _mouseProc = MouseCallback;
    }

    public bool Install(Action<KeyAction> onPhysicalKeyAction)
    {
        Uninstall();

        _onPhysicalKeyAction = onPhysicalKeyAction;
        ResetModifierTracking();
        _installedAtUtc = DateTime.UtcNow;

        using Process currentProcess = Process.GetCurrentProcess();
        using ProcessModule? mainModule = currentProcess.MainModule;
        IntPtr moduleHandle = Win32Api.GetModuleHandle(mainModule?.ModuleName);

        _keyboardHook = Win32Api.SetWindowsHookEx(Win32Api.WH_KEYBOARD_LL, _keyboardProc, moduleHandle, 0);
        if (_keyboardHook == IntPtr.Zero)
        {
            return false;
        }

        _mouseHook = Win32Api.SetWindowsHookEx(Win32Api.WH_MOUSE_LL, _mouseProc, moduleHandle, 0);
        if (_mouseHook == IntPtr.Zero)
        {
            Uninstall();
            return false;
        }

        return true;
    }

    public void Uninstall()
    {
        if (_keyboardHook != IntPtr.Zero)
        {
            Win32Api.UnhookWindowsHookEx(_keyboardHook);
            _keyboardHook = IntPtr.Zero;
        }
        if (_mouseHook != IntPtr.Zero)
        {
            Win32Api.UnhookWindowsHookEx(_mouseHook);
            _mouseHook = IntPtr.Zero;
        }
        _onPhysicalKeyAction = null;
        ResetModifierTracking();
    }

    private void ResetModifierTracking()
    {
        _lShift = _rShift = false;
        _lCtrl = _rCtrl = false;
        _lAlt = _rAlt = false;
        _lWin = _rWin = false;
    }

    private IntPtr KeyboardCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode < 0)
        {
            return Win32Api.CallNextHookEx(_keyboardHook, nCode, wParam, lParam);
        }

        var data = Marshal.PtrToStructure<Win32Api.KeyboardHookData>(lParam);

        // AI / programmatic synthetic events carry INJECTED flags -> let them pass straight through!
        bool isSynthetic = (data.flags & (Win32Api.LLKHF_INJECTED | Win32Api.LLKHF_LOWER_IL_INJECTED)) != 0;
        if (isSynthetic)
        {
            return Win32Api.CallNextHookEx(_keyboardHook, nCode, wParam, lParam);
        }

        int msg = wParam.ToInt32();
        bool isKeyDown = msg is Win32Api.WM_KEYDOWN or Win32Api.WM_SYSKEYDOWN;
        bool isKeyUp = msg is Win32Api.WM_KEYUP or Win32Api.WM_SYSKEYUP;

        if (UpdateModifierState(data.vkCode, isKeyDown, isKeyUp))
        {
            return new IntPtr(1);
        }

        if (isKeyDown)
        {
            bool ctrl = _lCtrl || _rCtrl;
            bool alt = _lAlt || _rAlt;
            bool win = _lWin || _rWin;

            // Ignore residual launch hotkey chord right after engaging
            if ((DateTime.UtcNow - _installedAtUtc).TotalMilliseconds < 350 && (ctrl || alt || win))
            {
                return new IntPtr(1);
            }

            bool shift = _lShift || _rShift;
            bool capsLock = (Win32Api.GetKeyState((int)KeyTranslator.VkCapital) & 0x0001) != 0;

            KeyAction action = KeyTranslator.Translate(data.vkCode, data.scanCode, shift, ctrl, alt, win, capsLock);
            if (action.Kind != KeyActionKind.Ignore)
            {
                _onPhysicalKeyAction?.Invoke(action);
            }
        }

        // Drop physical hardware keystroke so underlying apps never receive it
        return new IntPtr(1);
    }

    private IntPtr MouseCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode < 0)
        {
            return Win32Api.CallNextHookEx(_mouseHook, nCode, wParam, lParam);
        }

        var data = Marshal.PtrToStructure<Win32Api.MouseHookData>(lParam);

        // AI / programmatic synthetic mouse events carry INJECTED flags -> pass through!
        bool isSynthetic = (data.flags & (Win32Api.LLMHF_INJECTED | Win32Api.LLMHF_LOWER_IL_INJECTED)) != 0;
        if (isSynthetic)
        {
            return Win32Api.CallNextHookEx(_mouseHook, nCode, wParam, lParam);
        }

        // Drop physical mouse / touchpad movement, clicks, and scrolls
        return new IntPtr(1);
    }

    private bool UpdateModifierState(uint vkCode, bool isDown, bool isUp)
    {
        if (!isDown && !isUp) return false;
        bool state = isDown;

        switch (vkCode)
        {
            case VkLShift: _lShift = state; return true;
            case VkRShift: _rShift = state; return true;
            case VkShift: _lShift = state; return true;
            case VkLControl: _lCtrl = state; return true;
            case VkRControl: _rCtrl = state; return true;
            case VkControl: _lCtrl = state; return true;
            case VkLAlt: _lAlt = state; return true;
            case VkRAlt: _rAlt = state; return true;
            case VkAlt: _lAlt = state; return true;
            case VkLWin: _lWin = state; return true;
            case VkRWin: _rWin = state; return true;
            default: return false;
        }
    }

    public void Dispose()
    {
        Uninstall();
    }
}
