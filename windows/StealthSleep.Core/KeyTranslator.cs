using System.Text;

namespace StealthSleep.Core;

public enum KeyActionKind
{
    Submit,
    Backspace,
    Clear,
    Character,
    Ignore
}

public readonly record struct KeyAction(KeyActionKind Kind, string Text = "");

/// <summary>
/// Translates physical virtual-key codes into ASCII characters via ToUnicodeEx,
/// bypassing active Japanese/CJK IME composition while honoring the physical keyboard layout (JIS/US).
/// </summary>
public static class KeyTranslator
{
    public const uint VkReturn = 0x0D;
    public const uint VkBack = 0x08;
    public const uint VkEscape = 0x1B;
    public const uint VkShift = 0x10;
    public const uint VkCapital = 0x14;

    private const uint ToUnicodeDoNotModifyState = 0x04;

    public static KeyAction Translate(
        uint vkCode,
        uint scanCode,
        bool shiftPressed,
        bool ctrlPressed,
        bool altPressed,
        bool winPressed,
        bool capsLockOn,
        IntPtr? keyboardLayoutOverride = null)
    {
        if (vkCode == VkReturn) return new KeyAction(KeyActionKind.Submit);
        if (vkCode == VkBack) return new KeyAction(KeyActionKind.Backspace);
        if (vkCode == VkEscape) return new KeyAction(KeyActionKind.Clear);

        // Ignore Ctrl/Alt/Win shortcut chords so they never pollute the password buffer
        if (ctrlPressed || altPressed || winPressed)
        {
            return new KeyAction(KeyActionKind.Ignore);
        }

        byte[] keyState = new byte[256];
        if (shiftPressed)
        {
            keyState[VkShift] = 0x80;
        }
        if (capsLockOn)
        {
            keyState[VkCapital] = 0x01;
        }

        IntPtr hkl = keyboardLayoutOverride ?? Win32Api.GetKeyboardLayout(0);
        var buffer = new StringBuilder(8);
        int written = Win32Api.ToUnicodeEx(vkCode, scanCode, keyState, buffer, buffer.Capacity, ToUnicodeDoNotModifyState, hkl);
        if (written <= 0)
        {
            return new KeyAction(KeyActionKind.Ignore);
        }

        string raw = buffer.ToString(0, Math.Min(written, buffer.Length));
        var clean = new StringBuilder(raw.Length);
        foreach (char ch in raw)
        {
            if (ch >= 0x20 && ch != 0x7F)
            {
                clean.Append(ch);
            }
        }

        return clean.Length > 0
            ? new KeyAction(KeyActionKind.Character, clean.ToString())
            : new KeyAction(KeyActionKind.Ignore);
    }
}
