using System.Text.Json;

namespace StealthSleep.Core;

public sealed class ShortcutSettings
{
    public bool Enabled { get; set; } = true;
    /// <summary>Win32 RegisterHotKey modifier bitmask (default: MOD_CONTROL | MOD_ALT = 0x0003).</summary>
    public uint Modifiers { get; set; } = 0x0003;
    /// <summary>Virtual-Key code (default: 'L' = 0x4C).</summary>
    public uint VirtualKey { get; set; } = (uint)Keys.L;

    public string FormatDisplay()
    {
        if (!Enabled)
        {
            return L10n.Text("Disabled", "無効");
        }

        var parts = new List<string>(4);
        if ((Modifiers & 0x0002) != 0) parts.Add("Ctrl");
        if ((Modifiers & 0x0001) != 0) parts.Add("Alt");
        if ((Modifiers & 0x0004) != 0) parts.Add("Shift");
        if ((Modifiers & 0x0008) != 0) parts.Add("Win");
        parts.Add(((Keys)VirtualKey).ToString());
        return string.Join("+", parts);
    }
}

public sealed class AppConfig
{
    public PasswordRecord? Password { get; set; }
    public bool MuteSpeakersWhileLocked { get; set; }
    public bool DimDisplayBrightness { get; set; } = true;
    /// <summary>
    /// Performs a brief 1% -> 0% brightness nudge underneath the black curtain during
    /// periodic &amp; power-event re-assertions to bypass Monitor.sys 0 -> 0 no-op caching.
    /// </summary>
    public bool ForceBrightnessNudge { get; set; } = true;
    /// <summary>Interval in seconds between periodic brightness 0% re-assertions while locked.</summary>
    public int BrightnessReassertIntervalSeconds { get; set; } = 30;
    public ShortcutSettings LockShortcut { get; set; } = new();
}

public sealed class ConfigStore
{
    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        WriteIndented = true,
        PropertyNameCaseInsensitive = true
    };

    public string FilePath { get; }

    public ConfigStore(string? customPath = null)
    {
        if (!string.IsNullOrWhiteSpace(customPath))
        {
            FilePath = customPath;
        }
        else
        {
            string baseDir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            FilePath = Path.Combine(baseDir, "StealthSleep", "config.json");
        }
    }

    public AppConfig Load()
    {
        try
        {
            if (!File.Exists(FilePath))
            {
                return new AppConfig();
            }

            string json = File.ReadAllText(FilePath);
            return JsonSerializer.Deserialize<AppConfig>(json, JsonOptions) ?? new AppConfig();
        }
        catch
        {
            return new AppConfig();
        }
    }

    public void Save(AppConfig config)
    {
        string? dir = Path.GetDirectoryName(FilePath);
        if (!string.IsNullOrEmpty(dir))
        {
            Directory.CreateDirectory(dir);
        }

        string json = JsonSerializer.Serialize(config, JsonOptions);
        File.WriteAllText(FilePath, json);
    }
}
