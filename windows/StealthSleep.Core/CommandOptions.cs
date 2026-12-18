namespace StealthSleep.Core;

public sealed record LockCommandOptions(int? TimeoutSeconds, bool? MuteOverride);

public static class CommandOptions
{
    public static LockCommandOptions ParseCli(string[] args, int startIndex = 1)
    {
        int? timeout = null;
        bool? muteOverride = null;

        for (int i = startIndex; i < args.Length; i++)
        {
            string arg = args[i];
            if (arg is "--mute" or "-m")
            {
                muteOverride = true;
            }
            else if (arg == "--no-mute")
            {
                muteOverride = false;
            }
            else if ((arg is "--timeout" or "-t") && i + 1 < args.Length && int.TryParse(args[i + 1], out int sec) && sec > 0)
            {
                timeout = sec;
                i++;
            }
            else if (int.TryParse(arg, out int positionalSec) && positionalSec > 0)
            {
                timeout = positionalSec;
            }
        }

        return new LockCommandOptions(timeout, muteOverride);
    }

    public static string BuildIpcCommand(string verb, LockCommandOptions options)
    {
        var tokens = new List<string> { verb };
        if (options.TimeoutSeconds is int sec && sec > 0)
        {
            tokens.Add($"timeout={sec}");
        }
        if (options.MuteOverride is bool mute)
        {
            tokens.Add($"mute={(mute ? "true" : "false")}");
        }
        return string.Join(' ', tokens);
    }

    public static LockCommandOptions ParseIpcTokens(ReadOnlySpan<string> tokens)
    {
        int? timeout = null;
        bool? muteOverride = null;

        foreach (string token in tokens)
        {
            if (token == "mute=true")
            {
                muteOverride = true;
            }
            else if (token == "mute=false")
            {
                muteOverride = false;
            }
            else if (token.StartsWith("timeout=", StringComparison.Ordinal) &&
                     int.TryParse(token["timeout=".Length..], out int sec) && sec > 0)
            {
                timeout = sec;
            }
            else if (int.TryParse(token, out int rawSec) && rawSec > 0)
            {
                timeout = rawSec;
            }
        }

        return new LockCommandOptions(timeout, muteOverride);
    }
}
