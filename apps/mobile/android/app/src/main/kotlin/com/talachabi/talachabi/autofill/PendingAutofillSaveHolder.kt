package com.talachabi.talachabi.autofill

import android.os.SystemClock

/**
 * Ephemeral in-memory bridge for Android Autofill `onSaveRequest`.
 *
 * Security guarantees:
 * - Never writes captured passwords to disk, SharedPreferences, or Intent extras.
 * - Expires automatically after 2 minutes and wipes immediately upon consumption.
 */
object PendingAutofillSaveHolder {
    private const val TTL_MS = 120_000L

    data class PendingSave(
        val packageName: String,
        val appName: String?,
        val webDomain: String?,
        val isBrowser: Boolean,
        val username: String,
        val password: String,
        val capturedAtElapsedMs: Long,
    )

    @Volatile
    private var pending: PendingSave? = null

    @Synchronized
    fun store(
        packageName: String,
        appName: String?,
        webDomain: String?,
        isBrowser: Boolean,
        username: String,
        password: String,
    ) {
        pending = PendingSave(
            packageName = packageName,
            appName = appName,
            webDomain = webDomain,
            isBrowser = isBrowser,
            username = username,
            password = password,
            capturedAtElapsedMs = SystemClock.elapsedRealtime(),
        )
    }

    @Synchronized
    fun consume(): PendingSave? {
        val current = pending
        pending = null
        if (current == null) return null
        val age = SystemClock.elapsedRealtime() - current.capturedAtElapsedMs
        return if (age <= TTL_MS) current else null
    }

    @Synchronized
    fun clear() {
        pending = null
    }
}
