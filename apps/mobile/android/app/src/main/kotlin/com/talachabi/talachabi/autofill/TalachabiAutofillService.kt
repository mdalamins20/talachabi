package com.talachabi.talachabi.autofill

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.CancellationSignal
import android.service.autofill.AutofillService
import android.service.autofill.FillCallback
import android.service.autofill.FillRequest
import android.service.autofill.FillResponse
import android.service.autofill.InlinePresentation
import android.service.autofill.SaveCallback
import android.service.autofill.SaveInfo
import android.service.autofill.SaveRequest
import android.widget.RemoteViews
import androidx.annotation.RequiresApi
import androidx.autofill.inline.UiVersions
import androidx.autofill.inline.v1.InlineSuggestionUi
import com.talachabi.talachabi.MainActivity
import com.talachabi.talachabi.R

/**
 * Talachabi's official Android AutofillService (API 26+, 100% accessibility-free).
 *
 * - Supports Android 11+ Inline Keyboard Suggestions (Gboard, SwiftKey, etc.).
 * - Every fill request is gated behind biometric / vault authentication in MainActivity.
 * - Attaches SaveInfo so Android prompts to save new logins into Talachabi.
 * - Never persists plaintext credentials on disk or logs any secret fields.
 */
@RequiresApi(Build.VERSION_CODES.O)
class TalachabiAutofillService : AutofillService() {
    companion object {
        const val ACTION_AUTOFILL_FILL = "com.talachabi.action.AUTOFILL_FILL"
        const val ACTION_AUTOFILL_SAVE = "com.talachabi.action.AUTOFILL_SAVE"

        const val EXTRA_PACKAGE_NAME = "autofill_package_name"
        const val EXTRA_APP_NAME = "autofill_app_name"
        const val EXTRA_WEB_DOMAIN = "autofill_web_domain"
        const val EXTRA_IS_BROWSER = "autofill_is_browser"
        const val EXTRA_USERNAME_ID = "autofill_username_id"
        const val EXTRA_PASSWORD_ID = "autofill_password_id"
    }

    private fun resolveAppName(pkg: String): String? {
        return try {
            val info = packageManager.getApplicationInfo(pkg, 0)
            packageManager.getApplicationLabel(info)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
        } catch (_: Throwable) {
            null
        }
    }

    override fun onFillRequest(
        request: FillRequest,
        cancellationSignal: CancellationSignal,
        callback: FillCallback,
    ) {
        try {
            if (cancellationSignal.isCanceled) {
                callback.onSuccess(null)
                return
            }

            val form = AutofillStructureParser.parseAll(
                request.fillContexts.mapNotNull { it.structure },
            )
            if (form == null) {
                callback.onSuccess(null)
                return
            }

            val appName = if (!form.isBrowser) resolveAppName(form.packageName) else null
            val authIntent = Intent(this, MainActivity::class.java).apply {
                action = ACTION_AUTOFILL_FILL
                putExtra(EXTRA_PACKAGE_NAME, form.packageName)
                putExtra(EXTRA_APP_NAME, appName)
                putExtra(EXTRA_WEB_DOMAIN, form.webDomain)
                putExtra(EXTRA_IS_BROWSER, form.isBrowser)
                putExtra(EXTRA_USERNAME_ID, form.usernameId)
                putExtra(EXTRA_PASSWORD_ID, form.passwordId)
            }

            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    PendingIntent.FLAG_MUTABLE
                } else {
                    0
                }

            val authPendingIntent = PendingIntent.getActivity(
                this,
                request.id,
                authIntent,
                pendingFlags,
            )

            val targetLabel = form.webDomain ?: appName ?: form.packageName
            val presentation = RemoteViews(packageName, R.layout.autofill_item).apply {
                setTextViewText(R.id.autofill_title, "Talachabi")
                setTextViewText(R.id.autofill_subtitle, targetLabel)
            }

            val responseBuilder = FillResponse.Builder()

            // Android 11+ Inline Keyboard Suggestion (Gboard etc.)
            val inlinePresentation = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                try {
                    buildInlineAuthPresentation(request, authPendingIntent, targetLabel)
                } catch (_: Throwable) {
                    null
                }
            } else {
                null
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && inlinePresentation != null) {
                responseBuilder.setAuthentication(
                    form.allFieldIds,
                    authPendingIntent.intentSender,
                    presentation,
                    inlinePresentation,
                )
            } else {
                responseBuilder.setAuthentication(
                    form.allFieldIds,
                    authPendingIntent.intentSender,
                    presentation,
                )
            }

            // Attach SaveInfo so Android offers a Save-new-login prompt upon form submission.
            val saveTypes = buildSaveDataTypes(form)
            if (saveTypes != 0) {
                val requiredIds = listOfNotNull(form.passwordId ?: form.usernameId).toTypedArray()
                val optionalIds = listOfNotNull(
                    if (form.passwordId != null) form.usernameId else null,
                ).toTypedArray()

                val saveInfoBuilder = SaveInfo.Builder(saveTypes, requiredIds)
                if (optionalIds.isNotEmpty()) {
                    saveInfoBuilder.setOptionalIds(optionalIds)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    saveInfoBuilder.setFlags(SaveInfo.FLAG_SAVE_ON_ALL_VIEWS_INVISIBLE)
                }
                responseBuilder.setSaveInfo(saveInfoBuilder.build())
            }

            callback.onSuccess(responseBuilder.build())
        } catch (_: Throwable) {
            // Never crash in background AutofillService across Android 14-16 OEM variations.
            try {
                callback.onSuccess(null)
            } catch (_: Throwable) {
                // Ignore if callback already closed.
            }
        }
    }

    override fun onSaveRequest(request: SaveRequest, callback: SaveCallback) {
        try {
            val form = AutofillStructureParser.parseAll(
                request.fillContexts.mapNotNull { it.structure },
            )

            val username = form?.usernameValue?.trim().orEmpty()
            val password = form?.passwordValue.orEmpty()

            if (form == null || (username.isEmpty() && password.isEmpty())) {
                callback.onSuccess()
                return
            }

            val appName = if (!form.isBrowser) resolveAppName(form.packageName) else null

            // Keep captured secrets strictly in ephemeral RAM; never put password in Intent extras!
            PendingAutofillSaveHolder.store(
                packageName = form.packageName,
                appName = appName,
                webDomain = form.webDomain,
                isBrowser = form.isBrowser,
                username = username,
                password = password,
            )

            val saveIntent = Intent(this, MainActivity::class.java).apply {
                action = ACTION_AUTOFILL_SAVE
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        PendingIntent.FLAG_IMMUTABLE
                    } else {
                        0
                    }
                val pi = PendingIntent.getActivity(this, 9001, saveIntent, piFlags)
                callback.onSuccess(pi.intentSender)
            } else {
                startActivity(saveIntent)
                callback.onSuccess()
            }
        } catch (_: Throwable) {
            try {
                callback.onSuccess()
            } catch (_: Throwable) {
                // Ignore if callback already closed.
            }
        }
    }

    private fun buildSaveDataTypes(form: ParsedAutofillForm): Int {
        var types = 0
        if (form.usernameId != null) {
            types = types or SaveInfo.SAVE_DATA_TYPE_USERNAME or SaveInfo.SAVE_DATA_TYPE_EMAIL_ADDRESS
        }
        if (form.passwordId != null) types = types or SaveInfo.SAVE_DATA_TYPE_PASSWORD
        return types
    }

    @SuppressLint("RestrictedApi")
    @RequiresApi(Build.VERSION_CODES.R)
    private fun buildInlineAuthPresentation(
        request: FillRequest,
        attribution: PendingIntent,
        targetLabel: String,
    ): InlinePresentation? {
        val inlineRequest = request.inlineSuggestionsRequest ?: return null
        val spec = inlineRequest.inlinePresentationSpecs.firstOrNull() ?: return null
        val supportedVersions = UiVersions.getVersions(spec.style)
        if (!supportedVersions.contains(UiVersions.INLINE_UI_VERSION_1)) {
            return null
        }

        val slice = InlineSuggestionUi.newContentBuilder(attribution)
            .setTitle("Talachabi")
            .setSubtitle(targetLabel)
            .setStartIcon(Icon.createWithResource(this, R.mipmap.ic_launcher))
            .setContentDescription("Unlock Talachabi to autofill $targetLabel")
            .build()
            .slice

        return InlinePresentation(slice, spec, false)
    }
}
