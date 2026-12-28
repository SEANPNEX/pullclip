using System.Globalization;

namespace PullclipWindows.Localization;

public enum AppLanguage
{
    System,
    En,
    ZhHans
}

public static class L
{
    public static AppLanguage Current { get; set; } = AppLanguage.System;

    public static bool IsChinese => Current switch
    {
        AppLanguage.ZhHans => true,
        AppLanguage.En => false,
        _ => CultureInfo.CurrentUICulture.TwoLetterISOLanguageName.Equals("zh", StringComparison.OrdinalIgnoreCase)
    };

    public static string T(string en, string zh) => IsChinese ? zh : en;
}
