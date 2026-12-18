using System.Management;

namespace StealthSleep.Core;

/// <summary>
/// Controls built-in laptop panel brightness via Windows WMI (root\WMI).
/// On desktops or external monitors that do not expose WmiMonitorBrightness, operations no-op safely
/// while the WDA_EXCLUDEFROMCAPTURE blackout curtain keeps the screen pitch black.
/// </summary>
public sealed class BrightnessController
{
    private byte? _savedBrightness;
    private const byte MinRestoreBrightness = 45;

    public bool IsSupported => GetCurrentBrightness() is not null;

    public byte? GetCurrentBrightness()
    {
        try
        {
            using var searcher = new ManagementObjectSearcher(
                new ManagementScope(@"\\.\root\WMI"),
                new ObjectQuery("SELECT CurrentBrightness FROM WmiMonitorBrightness"));
            using ManagementObjectCollection results = searcher.Get();
            foreach (ManagementBaseObject obj in results)
            {
                if (obj["CurrentBrightness"] is not null)
                {
                    return Convert.ToByte(obj["CurrentBrightness"]);
                }
            }
        }
        catch
        {
            // Expected on desktop displays without WMI panel brightness support
        }
        return null;
    }

    public bool SetBrightness(byte levelPercent)
    {
        byte clamped = Math.Clamp(levelPercent, (byte)0, (byte)100);
        try
        {
            using var searcher = new ManagementObjectSearcher(
                new ManagementScope(@"\\.\root\WMI"),
                new ObjectQuery("SELECT * FROM WmiMonitorBrightnessMethods"));
            using ManagementObjectCollection results = searcher.Get();
            bool updated = false;
            foreach (ManagementObject obj in results)
            {
                obj.InvokeMethod("WmiSetBrightness", new object[] { 0u, clamped });
                updated = true;
            }
            return updated;
        }
        catch
        {
            return false;
        }
    }

    public void DimToZeroAndSave()
    {
        byte? current = GetCurrentBrightness();
        if (current is byte val)
        {
            _savedBrightness = val >= 5 ? val : MinRestoreBrightness;
            SetBrightness(0);
        }
        else
        {
            _savedBrightness = null;
        }
    }

    public void EnforceZeroIfDimmed()
    {
        if (_savedBrightness is null) return;
        byte? current = GetCurrentBrightness();
        if (current is byte val && val > 0)
        {
            SetBrightness(0);
        }
    }

    public void Restore()
    {
        if (_savedBrightness is byte saved)
        {
            SetBrightness(saved);
            _savedBrightness = null;
        }
    }

    public void EmergencyRestore()
    {
        byte? current = GetCurrentBrightness();
        if (current is byte val && val < 10)
        {
            SetBrightness(MinRestoreBrightness);
        }
    }
}
