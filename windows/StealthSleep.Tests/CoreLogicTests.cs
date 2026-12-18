using StealthSleep.Core;
using Xunit;

namespace StealthSleep.Tests;

public sealed class CoreLogicTests
{
    [Fact]
    public void PasswordVerifier_HashesWithUniqueSaltAndVerifiesCorrectly()
    {
        PasswordRecord rec1 = PasswordVerifier.CreateRecord("Stealth!2026", iterations: 10_000);
        PasswordRecord rec2 = PasswordVerifier.CreateRecord("Stealth!2026", iterations: 10_000);

        Assert.NotEqual(rec1.SaltBase64, rec2.SaltBase64);
        Assert.NotEqual(rec1.HashBase64, rec2.HashBase64);

        Assert.True(PasswordVerifier.Verify("Stealth!2026", rec1));
        Assert.True(PasswordVerifier.Verify("Stealth!2026", rec2));
        Assert.False(PasswordVerifier.Verify("stealth!2026", rec1));
        Assert.False(PasswordVerifier.Verify("wrong-password", rec1));
        Assert.False(PasswordVerifier.Verify("", rec1));
        Assert.False(PasswordVerifier.Verify("Stealth!2026", null));
    }

    [Fact]
    public void PasswordVerifier_HandlesMalformedRecordSafely()
    {
        var corrupted = new PasswordRecord("not-valid-base64!!!", "also-bad", 10_000);
        Assert.False(PasswordVerifier.Verify("anything", corrupted));
    }

    [Fact]
    public void ConfigStore_RoundTripsSettingsCleanly()
    {
        string tmpDir = Path.Combine(Path.GetTempPath(), $"StealthSleepTest_{Guid.NewGuid():N}");
        string cfgPath = Path.Combine(tmpDir, "config.json");
        try
        {
            var store = new ConfigStore(cfgPath);
            AppConfig initial = store.Load();
            Assert.Null(initial.Password);
            Assert.True(initial.DimDisplayBrightness);
            Assert.False(initial.MuteSpeakersWhileLocked);

            initial.Password = PasswordVerifier.CreateRecord("MySecret123", iterations: 10_000);
            initial.MuteSpeakersWhileLocked = true;
            initial.LockShortcut.Enabled = true;
            initial.LockShortcut.VirtualKey = (uint)Keys.K;
            store.Save(initial);

            AppConfig reloaded = store.Load();
            Assert.True(reloaded.MuteSpeakersWhileLocked);
            Assert.Equal((uint)Keys.K, reloaded.LockShortcut.VirtualKey);
            Assert.True(PasswordVerifier.Verify("MySecret123", reloaded.Password));
            Assert.False(PasswordVerifier.Verify("Other", reloaded.Password));
        }
        finally
        {
            if (Directory.Exists(tmpDir))
            {
                Directory.Delete(tmpDir, recursive: true);
            }
        }
    }

    [Fact]
    public void CommandOptions_ParsesCliAndRoundTripsIpc()
    {
        LockCommandOptions parsed = CommandOptions.ParseCli(new[] { "lock", "--mute", "--timeout", "45" });
        Assert.Equal(45, parsed.TimeoutSeconds);
        Assert.True(parsed.MuteOverride);

        string ipc = CommandOptions.BuildIpcCommand("lock", parsed);
        Assert.Equal("lock timeout=45 mute=true", ipc);

        string[] parts = ipc.Split(' ');
        LockCommandOptions reparsed = CommandOptions.ParseIpcTokens(parts.AsSpan(1));
        Assert.Equal(45, reparsed.TimeoutSeconds);
        Assert.True(reparsed.MuteOverride);

        LockCommandOptions noMute = CommandOptions.ParseCli(new[] { "dark", "--no-mute", "20" });
        Assert.Equal(20, noMute.TimeoutSeconds);
        Assert.False(noMute.MuteOverride);
    }

    [Fact]
    public void KeyTranslator_HandlesControlKeysAndAsciiLetters()
    {
        Assert.Equal(KeyActionKind.Submit, KeyTranslator.Translate(KeyTranslator.VkReturn, 0, false, false, false, false, false).Kind);
        Assert.Equal(KeyActionKind.Backspace, KeyTranslator.Translate(KeyTranslator.VkBack, 0, false, false, false, false, false).Kind);
        Assert.Equal(KeyActionKind.Clear, KeyTranslator.Translate(KeyTranslator.VkEscape, 0, false, false, false, false, false).Kind);

        // Shortcut chords must be ignored
        Assert.Equal(KeyActionKind.Ignore, KeyTranslator.Translate((uint)Keys.A, 0, false, true, false, false, false).Kind);
        Assert.Equal(KeyActionKind.Ignore, KeyTranslator.Translate((uint)Keys.A, 0, false, false, true, false, false).Kind);
        Assert.Equal(KeyActionKind.Ignore, KeyTranslator.Translate((uint)Keys.A, 0, false, false, false, true, false).Kind);

        // Regular ASCII translation via Win32 ToUnicodeEx
        KeyAction lowerA = KeyTranslator.Translate((uint)Keys.A, 0, false, false, false, false, false);
        Assert.Equal(KeyActionKind.Character, lowerA.Kind);
        Assert.Equal("a", lowerA.Text);

        KeyAction upperA = KeyTranslator.Translate((uint)Keys.A, 0, true, false, false, false, false);
        Assert.Equal(KeyActionKind.Character, upperA.Kind);
        Assert.Equal("A", upperA.Text);

        KeyAction digit1 = KeyTranslator.Translate((uint)Keys.D1, 0, false, false, false, false, false);
        Assert.Equal(KeyActionKind.Character, digit1.Kind);
        Assert.Equal("1", digit1.Text);
    }

    [Fact]
    public void ExcludeFromCapture_IsSupportedOnModernWindowsRunner()
    {
        Assert.True(CurtainOverlayManager.IsExcludeFromCaptureSupportedByOS);
    }

    [Fact]
    public void StealthLogger_WritesAndReadsTailCleanly()
    {
        string tmpDir = Path.Combine(Path.GetTempPath(), $"StealthSleepLogTest_{Guid.NewGuid():N}");
        string logPath = Path.Combine(tmpDir, "stealthsleep.log");
        try
        {
            var logger = new StealthLogger(logPath);
            logger.Info("Lock", "Test line 1");
            logger.Warn("PowerEvent", "Balanced reset");
            logger.Error("Brightness", "Sample error");

            string tail2 = logger.ReadTail(2);
            Assert.DoesNotContain("Test line 1", tail2);
            Assert.Contains("Balanced reset", tail2);
            Assert.Contains("Sample error", tail2);
        }
        finally
        {
            if (Directory.Exists(tmpDir))
            {
                Directory.Delete(tmpDir, recursive: true);
            }
        }
    }

    [Fact]
    public void ConfigStore_DefaultBrightnessReassertSettingsAreSensible()
    {
        var cfg = new AppConfig();
        Assert.True(cfg.DimDisplayBrightness);
        Assert.True(cfg.ForceBrightnessNudge);
        Assert.Equal(30, cfg.BrightnessReassertIntervalSeconds);
    }
}
