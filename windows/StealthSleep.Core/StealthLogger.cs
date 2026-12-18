using System.Text;

namespace StealthSleep.Core;

/// <summary>
/// Thread-safe rotating diagnostic log at %LOCALAPPDATA%\StealthSleep\stealthsleep.log
/// for investigating power-policy resets, brightness drift, and curtain events over SSH.
/// </summary>
public sealed class StealthLogger
{
    private const long MaxLogBytes = 512 * 1024;
    private readonly object _gate = new();

    public static StealthLogger Shared { get; } = new();

    public string LogPath { get; }

    public StealthLogger(string? customPath = null)
    {
        if (!string.IsNullOrWhiteSpace(customPath))
        {
            LogPath = customPath;
        }
        else
        {
            string baseDir = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            LogPath = Path.Combine(baseDir, "StealthSleep", "stealthsleep.log");
        }
    }

    public void Info(string category, string message) => Write("INFO", category, message);

    public void Warn(string category, string message) => Write("WARN", category, message);

    public void Error(string category, string message) => Write("ERR ", category, message);

    private void Write(string level, string category, string message)
    {
        string line = $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} [{level}] [{category}] {message}{Environment.NewLine}";
        lock (_gate)
        {
            try
            {
                string? dir = Path.GetDirectoryName(LogPath);
                if (!string.IsNullOrEmpty(dir))
                {
                    Directory.CreateDirectory(dir);
                }

                if (File.Exists(LogPath) && new FileInfo(LogPath).Length >= MaxLogBytes)
                {
                    string backup = LogPath + ".1";
                    if (File.Exists(backup)) File.Delete(backup);
                    File.Move(LogPath, backup);
                }

                File.AppendAllText(LogPath, line, new UTF8Encoding(false));
            }
            catch
            {
                // Logging must never crash or disrupt StealthSleep
            }
        }
    }

    public string ReadTail(int maxLines = 60)
    {
        lock (_gate)
        {
            try
            {
                if (!File.Exists(LogPath))
                {
                    return $"(No log file yet at {LogPath})";
                }

                string[] lines = File.ReadAllLines(LogPath);
                int start = Math.Max(0, lines.Length - Math.Max(1, maxLines));
                return string.Join(Environment.NewLine, lines.Skip(start));
            }
            catch (Exception ex)
            {
                return $"(Failed to read log: {ex.Message})";
            }
        }
    }
}
