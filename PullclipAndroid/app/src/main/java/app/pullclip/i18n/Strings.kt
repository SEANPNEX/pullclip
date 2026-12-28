package app.pullclip.i18n

import java.util.Locale

enum class AppLanguage(val label: String) {
    SYSTEM("Follow System / 跟随系统"),
    EN("English"),
    ZH_HANS("简体中文"),
}

object Strings {
    fun isChinese(lang: AppLanguage): Boolean = when (lang) {
        AppLanguage.ZH_HANS -> true
        AppLanguage.EN -> false
        AppLanguage.SYSTEM -> Locale.getDefault().language.lowercase().startsWith("zh")
    }

    fun t(lang: AppLanguage, en: String, zh: String): String = if (isChinese(lang)) zh else en
}
