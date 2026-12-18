using System.Globalization;

namespace StealthSleep.Core;

public static class L10n
{
    public static bool IsJapanese =>
        CultureInfo.CurrentUICulture.TwoLetterISOLanguageName.Equals("ja", StringComparison.OrdinalIgnoreCase);

    public static string Text(string en, string ja) => IsJapanese ? ja : en;
}
