// SPDX-License-Identifier: AGPL-3.0-only
// SPDX-FileCopyrightText: 2026 Ning Bao
package org.sodiumos.remote

import android.app.Activity
import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.LocaleList

/**
 * The app's own language (Settings › Language and the first launch, as on the Mac): one of the ten, or [SYSTEM] to
 * follow the device's. Android 13 and later keep it themselves (`LocaleManager`, the same setting as the system's
 * App languages page, which lists the ten from res/xml/locales_config.xml) and recreate the screens. Android 12 and
 * earlier keep it in [Prefs], and each screen applies it in `attachBaseContext` through [wrap], then `recreate`s.
 */
object Language {
    const val SYSTEM = "system"

    /** The ten, by the Mac's names for its localizations (each values folder's `lang_code`). */
    val codes = listOf("en", "en-GB", "en-AU", "zh-Hans", "zh-Hant", "ja", "ko", "es", "fr", "de")

    /** The tag that picks each one's values folder (plain `en` and `zh-Hans` would match others first). */
    private val tags = mapOf(
        "en" to "en-US", "en-GB" to "en-GB", "en-AU" to "en-AU", "zh-Hans" to "zh-CN", "zh-Hant" to "zh-TW",
        "ja" to "ja", "ko" to "ko", "es" to "es", "fr" to "fr", "de" to "de",
    )

    /** A language's name in itself, the same in every language, so a person finds their own. */
    fun endonym(code: String): String = when (code) {
        "en" -> "English"
        "en-GB" -> "English (UK)"
        "en-AU" -> "English (Australia)"
        "zh-Hans" -> "简体中文"
        "zh-Hant" -> "繁體中文"
        "ja" -> "日本語"
        "ko" -> "한국어"
        "es" -> "Español"
        "fr" -> "Français"
        "de" -> "Deutsch"
        else -> code
    }

    /** [SYSTEM], or the language set for this app (here or on Android's own page). */
    fun choice(c: Context): String {
        if (Build.VERSION.SDK_INT >= 33) {
            val set = c.getSystemService(LocaleManager::class.java).applicationLocales
            return if (set.isEmpty) SYSTEM else resolve(c, set)
        }
        return Prefs(c).language?.takeIf { it in codes } ?: SYSTEM
    }

    /** The one of the ten that the device's own languages give the app. */
    fun system(c: Context): String = resolve(c,
        if (Build.VERSION.SDK_INT >= 33) c.getSystemService(LocaleManager::class.java).systemLocales
        else Resources.getSystem().configuration.locales)

    /** Sets the app's language and shows it at once ([SYSTEM] follows the device again). */
    fun set(activity: Activity, code: String) {
        if (Build.VERSION.SDK_INT >= 33) {
            // Android recreates the app's screens in the new language.
            activity.getSystemService(LocaleManager::class.java).applicationLocales =
                if (code == SYSTEM) LocaleList.getEmptyLocaleList() else LocaleList.forLanguageTags(tags[code])
        } else {
            Prefs(activity).language = code.takeIf { it != SYSTEM }
            activity.recreate()
        }
    }

    /**
     * A screen's context in the app's language, on Android 12 and earlier (from `attachBaseContext`). Only the
     * locale is overridden, so the screen still follows the device's dark mode, size and density.
     */
    fun wrap(base: Context): Context {
        if (Build.VERSION.SDK_INT >= 33) return base
        val code = Prefs(base).language?.takeIf { it in codes }
        val locales = if (code == null) Resources.getSystem().configuration.locales else LocaleList.forLanguageTags(tags[code])
        // Dates and times ("3 Nov, 10:02", "3 weeks ago") follow the default locale.
        LocaleList.setDefault(locales)
        if (code == null) return base
        return base.createConfigurationContext(Configuration().apply { setLocales(locales) })
    }

    /** On Android 13 and later, a choice made on Android 12 and earlier moves to the system's own setting. */
    fun migrate(c: Context) {
        if (Build.VERSION.SDK_INT < 33) return
        val prefs = Prefs(c)
        val code = prefs.language ?: return
        val lm = c.getSystemService(LocaleManager::class.java)
        if (lm.applicationLocales.isEmpty && code in codes) lm.applicationLocales = LocaleList.forLanguageTags(tags[code])
        prefs.language = null
    }

    /** Which of the ten Android's resource matching picks for these locales (the values folder's `lang_code`). */
    private fun resolve(c: Context, locales: LocaleList): String =
        c.createConfigurationContext(Configuration().apply { setLocales(locales) }).getString(R.string.lang_code)
}
