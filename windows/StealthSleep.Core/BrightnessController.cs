using System.Management;
using System.Runtime.InteropServices;

namespace StealthSleep.Core;

public sealed record BrightnessReassertReport(
    byte? WmiBefore,
    byte? IoctlAcBefore,
    byte? IoctlDcBefore,
    bool WmiApplied,
    bool IoctlApplied,
    bool UsedNudge);

/// <summary>
/// Controls built-in laptop panel brightness via BOTH Windows WMI (root\WMI) and direct
/// \\.\LCD IOCTL_VIDEO_SET_DISPLAY_BRIGHTNESS (when permitted), with 1% -> 0% "nudge"
/// re-synchronization to defeat Monitor.sys 0 -> 0 no-op caching after UMDF/WUDFHost
/// power-policy resets. Never turns off the display power state so AI screen capture stays 100% live.
/// </summary>
public sealed class BrightnessController
{
    private const byte MinRestoreBrightness = 45;
    private readonly object _opGate = new();
    private readonly StealthLogger _logger;

    private byte? _savedBrightness;
    private int _isDimmed;
    private int _workerBusy;

    public bool IsDimmed => Volatile.Read(ref _isDimmed) != 0;
    public int ReassertCount { get; private set; }
    public DateTime? LastReassertUtc { get; private set; }
    public byte? LastObservedWmiBrightness { get; private set; }

    public BrightnessController(StealthLogger? logger = null)
    {
        _logger = logger ?? StealthLogger.Shared;
    }

    public bool IsSupported => GetCurrentBrightness() is not null || TryQueryLcdIoctl(out _, out _);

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
                    byte val = Convert.ToByte(obj["CurrentBrightness"]);
                    LastObservedWmiBrightness = val;
                    return val;
                }
            }
        }
        catch
        {
            // Expected on desktops / monitors without WMI panel brightness support
        }
        return null;
    }

    public bool TryQueryLcdIoctl(out byte acBrightness, out byte dcBrightness)
    {
        acBrightness = 0;
        dcBrightness = 0;
        IntPtr handle = Win32Api.CreateFileW(
            @"\\.\LCD",
            Win32Api.GENERIC_READ,
            Win32Api.FILE_SHARE_READ | Win32Api.FILE_SHARE_WRITE,
            IntPtr.Zero,
            Win32Api.OPEN_EXISTING,
            0,
            IntPtr.Zero);
        if (handle == Win32Api.INVALID_HANDLE_VALUE || handle == IntPtr.Zero)
        {
            return false;
        }
        try
        {
            bool ok = Win32Api.DeviceIoControl(
                handle,
                Win32Api.IOCTL_VIDEO_QUERY_DISPLAY_BRIGHTNESS,
                IntPtr.Zero,
                0,
                out Win32Api.DisplayBrightnessIoctl data,
                Marshal.SizeOf<Win32Api.DisplayBrightnessIoctl>(),
                out _,
                IntPtr.Zero);
            if (ok)
            {
                acBrightness = data.ACBrightness;
                dcBrightness = data.DCBrightness;
                return true;
            }
        }
        finally
        {
            Win32Api.CloseHandle(handle);
        }
        return false;
    }

    public bool SetBrightnessWmi(byte levelPercent)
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
                using ManagementBaseObject inParams = obj.GetMethodParameters("WmiSetBrightness");
                inParams["Timeout"] = 0u;
                inParams["Brightness"] = clamped;
                obj.InvokeMethod("WmiSetBrightness", inParams, null);
                updated = true;
            }
            return updated;
        }
        catch (Exception ex)
        {
            _logger.Warn("Brightness", $"WmiSetBrightness({clamped}) failed: {ex.Message}");
            return false;
        }
    }

    public bool SetBrightnessLcdIoctl(byte levelPercent)
    {
        byte clamped = Math.Clamp(levelPercent, (byte)0, (byte)100);
        IntPtr handle = Win32Api.CreateFileW(
            @"\\.\LCD",
            Win32Api.GENERIC_READ | Win32Api.GENERIC_WRITE,
            Win32Api.FILE_SHARE_READ | Win32Api.FILE_SHARE_WRITE,
            IntPtr.Zero,
            Win32Api.OPEN_EXISTING,
            0,
            IntPtr.Zero);
        if (handle == Win32Api.INVALID_HANDLE_VALUE || handle == IntPtr.Zero)
        {
            return false;
        }
        try
        {
            var payload = new Win32Api.DisplayBrightnessIoctl
            {
                DisplayPolicy = 3, // Apply to BOTH AC and DC policies so policy switches stay at target
                ACBrightness = clamped,
                DCBrightness = clamped
            };
            return Win32Api.DeviceIoControl(
                handle,
                Win32Api.IOCTL_VIDEO_SET_DISPLAY_BRIGHTNESS,
                ref payload,
                Marshal.SizeOf<Win32Api.DisplayBrightnessIoctl>(),
                IntPtr.Zero,
                0,
                out _,
                IntPtr.Zero);
        }
        finally
        {
            Win32Api.CloseHandle(handle);
        }
    }

    public void DimToZeroAndSave()
    {
        lock (_opGate)
        {
            byte? currentWmi = GetCurrentBrightness();
            bool hasIoctl = TryQueryLcdIoctl(out byte ioctlAc, out byte ioctlDc);

            if (currentWmi is byte val)
            {
                _savedBrightness = val >= 5 ? val : MinRestoreBrightness;
            }
            else if (hasIoctl)
            {
                byte maxCur = Math.Max(ioctlAc, ioctlDc);
                _savedBrightness = maxCur >= 5 ? maxCur : MinRestoreBrightness;
            }
            else
            {
                _savedBrightness = null;
                Volatile.Write(ref _isDimmed, 0);
                _logger.Info("Brightness", "No WMI or \\\\.\\LCD brightness interface exposed; curtain-only blackout active.");
                return;
            }

            Volatile.Write(ref _isDimmed, 1);
            bool wmiOk = SetBrightnessWmi(0);
            bool ioctlOk = SetBrightnessLcdIoctl(0);
            ReassertCount = 1;
            LastReassertUtc = DateTime.UtcNow;

            _logger.Info(
                "Brightness",
                $"Dimmed to 0% (saved={_savedBrightness}%, wmiBefore={currentWmi?.ToString() ?? "n/a"}, ioctlBefore={(hasIoctl ? $"{ioctlAc}/{ioctlDc}" : "n/a")}, wmiOk={wmiOk}, ioctlOk={ioctlOk})");
        }
    }

    /// <summary>
    /// Runs brightness re-assertion on a background thread so WMI RPC calls never block
    /// the UI message loop or WH_KEYBOARD_LL / WH_MOUSE_LL hooks.
    /// When forceNudge is true, performs a brief 1% -> 0% transition (25ms) underneath the black
    /// curtain so Monitor.sys does not skip ACPI _BCM reprogramming when cached brightness is already 0.
    /// </summary>
    public void ReassertZeroAsync(string reason, bool forceNudge)
    {
        if (!IsDimmed) return;
        if (Interlocked.CompareExchange(ref _workerBusy, 1, 0) != 0)
        {
            return; // Avoid stacking overlapping WMI calls
        }

        _ = Task.Run(() =>
        {
            try
            {
                ReassertZeroSync(reason, forceNudge);
            }
            finally
            {
                Volatile.Write(ref _workerBusy, 0);
            }
        });
    }

    public BrightnessReassertReport? ReassertZeroSync(string reason, bool forceNudge)
    {
        lock (_opGate)
        {
            if (!IsDimmed) return null;

            byte? wmiBefore = GetCurrentBrightness();
            bool hasIoctl = TryQueryLcdIoctl(out byte ioctlAc, out byte ioctlDc);
            bool driftDetected = (wmiBefore is byte w && w > 0) || (hasIoctl && (ioctlAc > 0 || ioctlDc > 0));

            bool wmiOk;
            bool ioctlOk;
            bool usedNudge = false;

            if (forceNudge && !driftDetected)
            {
                // Defeat Monitor.sys 0 -> 0 no-op cache: briefly write 1% then 0% beneath the #000000 curtain
                usedNudge = true;
                _ = SetBrightnessWmi(1);
                _ = SetBrightnessLcdIoctl(1);
                Thread.Sleep(25);
                wmiOk = SetBrightnessWmi(0);
                ioctlOk = SetBrightnessLcdIoctl(0);
            }
            else
            {
                wmiOk = SetBrightnessWmi(0);
                ioctlOk = SetBrightnessLcdIoctl(0);
            }

            ReassertCount++;
            LastReassertUtc = DateTime.UtcNow;

            if (driftDetected)
            {
                _logger.Warn(
                    "Brightness",
                    $"DRIFT DETECTED ({reason}): wmiBefore={wmiBefore?.ToString() ?? "n/a"}, ioctlBefore={(hasIoctl ? $"{ioctlAc}/{ioctlDc}" : "n/a")} -> re-applied 0% (wmiOk={wmiOk}, ioctlOk={ioctlOk})");
            }
            else if (reason != "periodic")
            {
                _logger.Info(
                    "Brightness",
                    $"Reassert ({reason}, nudge={usedNudge}): wmiBefore={wmiBefore?.ToString() ?? "n/a"}, ioctlBefore={(hasIoctl ? $"{ioctlAc}/{ioctlDc}" : "n/a")}, wmiOk={wmiOk}, ioctlOk={ioctlOk}");
            }

            return new BrightnessReassertReport(
                wmiBefore,
                hasIoctl ? ioctlAc : null,
                hasIoctl ? ioctlDc : null,
                wmiOk,
                ioctlOk,
                usedNudge);
        }
    }

    public void Restore()
    {
        lock (_opGate)
        {
            Volatile.Write(ref _isDimmed, 0);
            if (_savedBrightness is byte saved)
            {
                bool wmiOk = SetBrightnessWmi(saved);
                bool ioctlOk = SetBrightnessLcdIoctl(saved);
                _logger.Info("Brightness", $"Restored to {saved}% (wmiOk={wmiOk}, ioctlOk={ioctlOk})");
                _savedBrightness = null;
            }
        }
    }

    public void EmergencyRestore()
    {
        lock (_opGate)
        {
            Volatile.Write(ref _isDimmed, 0);
            byte? current = GetCurrentBrightness();
            if (current is byte val && val < 10)
            {
                _ = SetBrightnessWmi(MinRestoreBrightness);
                _ = SetBrightnessLcdIoctl(MinRestoreBrightness);
                _logger.Warn("Brightness", $"Emergency restored brightness from {val}% to {MinRestoreBrightness}%");
            }
        }
    }
}
