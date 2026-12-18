using System.Runtime.InteropServices;

namespace StealthSleep.Core;

/// <summary>
/// Mutes all active Windows audio output endpoints (speakers, headphones, system alert outputs)
/// via native Windows Core Audio COM interfaces without third-party dependencies,
/// restoring every endpoint's original mute state on unlock.
/// </summary>
public sealed class AudioController
{
    private const uint DeviceStateActive = 0x00000001;
    private const uint ClsCtxAll = 0x17;
    private const int DataFlowRender = 0;

    private static readonly Guid ClsidEnumerator = new("BCDE0395-E52F-467C-8E3D-C4579291692E");
    private static readonly Guid IidEndpointVolume = new("5CDF2C82-841E-4546-9722-0CF74078229A");

    private readonly Dictionary<string, bool> _savedMuteStates = new(StringComparer.OrdinalIgnoreCase);
    private DateTime _lastScanUtc = DateTime.MinValue;

    public bool IsEnforcingMute { get; private set; }

    public int ActiveOutputDeviceCount => EnumerateEndpoints().Count;

    public bool IsSupported => ActiveOutputDeviceCount > 0;

    public bool EngageMuteAll()
    {
        _savedMuteStates.Clear();
        _lastScanUtc = DateTime.UtcNow;

        bool anyMuted = MuteAllTracked();
        IsEnforcingMute = anyMuted;
        return anyMuted;
    }

    public void EnforceMuteIfActive()
    {
        if (!IsEnforcingMute) return;
        if ((DateTime.UtcNow - _lastScanUtc).TotalSeconds < 2.0) return;

        _lastScanUtc = DateTime.UtcNow;
        MuteAllTracked();
    }

    public void RestoreAll()
    {
        if (!IsEnforcingMute && _savedMuteStates.Count == 0) return;

        try
        {
            foreach (var (id, volume) in EnumerateEndpoints())
            {
                try
                {
                    if (_savedMuteStates.TryGetValue(id, out bool wasMuted))
                    {
                        Guid ctx = Guid.Empty;
                        volume.SetMute(wasMuted, ref ctx);
                    }
                }
                finally
                {
                    Marshal.ReleaseComObject(volume);
                }
            }
        }
        catch
        {
            // Ignore transient device unplug errors during cleanup
        }
        finally
        {
            _savedMuteStates.Clear();
            IsEnforcingMute = false;
        }
    }

    private bool MuteAllTracked()
    {
        bool anyMuted = false;
        try
        {
            foreach (var (id, volume) in EnumerateEndpoints())
            {
                try
                {
                    volume.GetMute(out bool currentlyMuted);
                    if (!_savedMuteStates.ContainsKey(id))
                    {
                        _savedMuteStates[id] = currentlyMuted;
                    }
                    if (!currentlyMuted)
                    {
                        Guid ctx = Guid.Empty;
                        volume.SetMute(true, ref ctx);
                    }
                    anyMuted = true;
                }
                finally
                {
                    Marshal.ReleaseComObject(volume);
                }
            }
        }
        catch
        {
            // Skip unavailable audio service
        }
        return anyMuted;
    }

    private static List<(string Id, IEndpointVolume Volume)> EnumerateEndpoints()
    {
        var list = new List<(string, IEndpointVolume)>();
        object? rawEnum = null;
        IDeviceCollection? collection = null;
        try
        {
            Type? enumType = Type.GetTypeFromCLSID(ClsidEnumerator);
            if (enumType is null) return list;

            rawEnum = Activator.CreateInstance(enumType);
            if (rawEnum is not IDeviceEnumerator enumerator) return list;

            if (enumerator.EnumAudioEndpoints(DataFlowRender, DeviceStateActive, out collection) != 0 || collection is null)
            {
                return list;
            }

            collection.GetCount(out uint count);
            for (uint i = 0; i < count; i++)
            {
                IDevice? device = null;
                try
                {
                    if (collection.Item(i, out device) != 0 || device is null) continue;
                    device.GetId(out string id);
                    Guid iid = IidEndpointVolume;
                    if (device.Activate(ref iid, ClsCtxAll, IntPtr.Zero, out object volObj) == 0 &&
                        volObj is IEndpointVolume volume)
                    {
                        list.Add((id, volume));
                    }
                }
                finally
                {
                    if (device is not null) Marshal.ReleaseComObject(device);
                }
            }
        }
        catch
        {
            // Cleanly return empty list if Core Audio is unavailable (e.g. headless CI runner)
        }
        finally
        {
            if (collection is not null) Marshal.ReleaseComObject(collection);
            if (rawEnum is not null) Marshal.ReleaseComObject(rawEnum);
        }
        return list;
    }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDeviceEnumerator
    {
        [PreserveSig]
        int EnumAudioEndpoints(int dataFlow, uint stateMask, out IDeviceCollection devices);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDeviceCollection
    {
        [PreserveSig]
        int GetCount(out uint count);

        [PreserveSig]
        int Item(uint index, out IDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevice
    {
        [PreserveSig]
        int Activate(ref Guid iid, uint clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object result);

        [PreserveSig]
        int OpenPropertyStore(uint access, out IntPtr store);

        [PreserveSig]
        int GetId([MarshalAs(UnmanagedType.LPWStr)] out string deviceId);
    }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IEndpointVolume
    {
        [PreserveSig] int Slot0(IntPtr p);
        [PreserveSig] int Slot1(IntPtr p);
        [PreserveSig] int Slot2(out uint c);
        [PreserveSig] int Slot3(float f, ref Guid g);
        [PreserveSig] int Slot4(float f, ref Guid g);
        [PreserveSig] int Slot5(out float f);
        [PreserveSig] int Slot6(out float f);
        [PreserveSig] int Slot7(uint c, float f, ref Guid g);
        [PreserveSig] int Slot8(uint c, float f, ref Guid g);
        [PreserveSig] int Slot9(uint c, out float f);
        [PreserveSig] int Slot10(uint c, out float f);

        [PreserveSig]
        int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid eventContext);

        [PreserveSig]
        int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }
}
