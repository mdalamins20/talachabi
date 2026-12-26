package com.talachabi.talachabi.autofill

import android.app.assist.AssistStructure
import android.os.Build
import android.text.InputType
import android.view.View
import android.view.autofill.AutofillId
import androidx.annotation.RequiresApi

/**
 * Parsed representation of a login form discovered via Android's official AssistStructure.
 * 100% accessibility-free; never logs field values.
 */
data class ParsedAutofillForm(
    val packageName: String,
    val webDomain: String?,
    val isBrowser: Boolean,
    val usernameId: AutofillId?,
    val passwordId: AutofillId?,
    val usernameValue: String?,
    val passwordValue: String?,
) {
    val hasFillableFields: Boolean
        get() = usernameId != null || passwordId != null

    val allFieldIds: Array<AutofillId>
        get() = listOfNotNull(usernameId, passwordId).toTypedArray()
}

@RequiresApi(Build.VERSION_CODES.O)
object AutofillStructureParser {
    private const val SELF_PACKAGE = "com.talachabi.talachabi"

    private val knownBrowsers = setOf(
        "com.android.chrome",
        "com.chrome.beta",
        "com.chrome.dev",
        "com.chrome.canary",
        "org.mozilla.firefox",
        "org.mozilla.firefox_beta",
        "org.mozilla.fenix",
        "org.mozilla.focus",
        "com.brave.browser",
        "com.microsoft.emmx",
        "com.opera.browser",
        "com.opera.mini.native",
        "com.sec.android.app.sbrowser",
        "com.duckduckgo.mobile.android",
        "com.vivaldi.browser",
        "app.vanadium.browser",
        "org.cromite.cromite",
        "com.kiwibrowser.browser",
    )

    fun parseAll(structures: List<AssistStructure>): ParsedAutofillForm? {
        if (structures.isEmpty()) return null
        var bestPkg = ""
        var bestDomain: String? = null
        var bestIsBrowser = false
        var bestUserId: AutofillId? = null
        var bestPassId: AutofillId? = null
        var bestUserVal: String? = null
        var bestPassVal: String? = null

        for (structure in structures) {
            val parsed = parse(structure) ?: continue
            if (parsed.packageName.isNotEmpty()) bestPkg = parsed.packageName
            if (parsed.isBrowser) bestIsBrowser = true
            if (!parsed.webDomain.isNullOrEmpty()) bestDomain = parsed.webDomain
            if (parsed.usernameId != null) bestUserId = parsed.usernameId
            if (parsed.passwordId != null) bestPassId = parsed.passwordId
            if (!parsed.usernameValue.isNullOrBlank()) bestUserVal = parsed.usernameValue
            if (!parsed.passwordValue.isNullOrEmpty()) bestPassVal = parsed.passwordValue
        }

        if (bestPkg.isEmpty()) return null
        val merged = ParsedAutofillForm(
            packageName = bestPkg,
            webDomain = bestDomain,
            isBrowser = bestIsBrowser,
            usernameId = bestUserId,
            passwordId = bestPassId,
            usernameValue = bestUserVal,
            passwordValue = bestPassVal,
        )
        if (!merged.hasFillableFields) return null
        if (merged.isBrowser && merged.webDomain.isNullOrEmpty()) return null
        return merged
    }

    fun parse(structure: AssistStructure): ParsedAutofillForm? {
        val pkg = structure.activityComponent?.packageName?.trim().orEmpty()
        if (pkg.isEmpty() || pkg == SELF_PACKAGE) return null

        val isBrowser = knownBrowsers.contains(pkg.lowercase())
        var usernameId: AutofillId? = null
        var passwordId: AutofillId? = null
        var usernameValue: String? = null
        var passwordValue: String? = null
        var fallbackCandidateId: AutofillId? = null
        var fallbackCandidateValue: String? = null
        var focusedWebDomain: String? = null
        val inputFieldDomains = linkedSetOf<String>()
        val seenWebDomains = linkedSetOf<String>()

        fun visit(node: AssistStructure.ViewNode, inheritedDomain: String?) {
            val nodeDomain = node.webDomain?.trim()?.lowercase()?.takeIf { it.isNotEmpty() }
            val effectiveDomain = nodeDomain ?: inheritedDomain
            if (nodeDomain != null) {
                seenWebDomains.add(nodeDomain)
            }
            if (node.isFocused && effectiveDomain != null) {
                focusedWebDomain = effectiveDomain
            }

            val autofillId = node.autofillId
            if (autofillId != null && isEditableField(node)) {
                val fieldKind = classifyField(node)
                val textVal = extractTextValue(node)
                when (fieldKind) {
                    FieldKind.PASSWORD -> {
                        if (effectiveDomain != null) inputFieldDomains.add(effectiveDomain)
                        if (passwordId == null || node.isFocused || !textVal.isNullOrEmpty()) {
                            passwordId = autofillId
                            if (!textVal.isNullOrEmpty() || passwordValue.isNullOrEmpty()) {
                                passwordValue = textVal
                            }
                        }
                    }
                    FieldKind.USERNAME -> {
                        if (effectiveDomain != null) inputFieldDomains.add(effectiveDomain)
                        if (usernameId == null || node.isFocused || !textVal.isNullOrBlank()) {
                            usernameId = autofillId
                            if (!textVal.isNullOrBlank() || usernameValue.isNullOrBlank()) {
                                usernameValue = textVal
                            }
                        }
                    }
                    FieldKind.OTHER -> {
                        // Remember the nearest editable text/phone/number field appearing before
                        // the password field so logins using phone, account ID, or unlabeled fields
                        // are still detected cleanly alongside the password.
                        if (passwordId == null && !isSearchOrOtpField(node)) {
                            fallbackCandidateId = autofillId
                            fallbackCandidateValue = textVal
                        }
                    }
                }
            }

            for (i in 0 until node.childCount) {
                visit(node.getChildAt(i), effectiveDomain)
            }
        }

        for (w in 0 until structure.windowNodeCount) {
            val root = structure.getWindowNodeAt(w).rootViewNode
            if (root != null) {
                visit(root, null)
            }
        }

        if (usernameId == null && passwordId != null && fallbackCandidateId != null) {
            usernameId = fallbackCandidateId
            usernameValue = fallbackCandidateValue
        }

        // Security: Prefer focused node's domain or the exact domain of the login input
        // nodes themselves (so unrelated ad/reCAPTCHA iframes on the page never break
        // detection or saving, while conflicting login-input origins still fail-closed!).
        val resolvedDomain = when {
            focusedWebDomain != null -> focusedWebDomain
            inputFieldDomains.size == 1 -> inputFieldDomains.first()
            seenWebDomains.size == 1 -> seenWebDomains.first()
            else -> null
        }

        val form = ParsedAutofillForm(
            packageName = pkg,
            webDomain = resolvedDomain,
            isBrowser = isBrowser,
            usernameId = usernameId,
            passwordId = passwordId,
            usernameValue = usernameValue,
            passwordValue = passwordValue,
        )

        if (!form.hasFillableFields) return null
        // Fail-closed: browsers MUST expose a verifiable webDomain.
        if (form.isBrowser && form.webDomain.isNullOrEmpty()) return null
        return form
    }

    private enum class FieldKind { USERNAME, PASSWORD, OTHER }

    private fun isEditableField(node: AssistStructure.ViewNode): Boolean {
        if (node.autofillType == View.AUTOFILL_TYPE_TEXT) return true
        val htmlTag = node.htmlInfo?.tag?.lowercase()
        if (htmlTag == "input") {
            val typeAttr = htmlAttr(node, "type")?.lowercase() ?: "text"
            return typeAttr in setOf("text", "email", "password", "tel", "number", "search")
        }
        val inputClass = node.inputType and InputType.TYPE_MASK_CLASS
        if (inputClass == InputType.TYPE_CLASS_TEXT ||
            inputClass == InputType.TYPE_CLASS_PHONE ||
            inputClass == InputType.TYPE_CLASS_NUMBER
        ) {
            return true
        }
        val className = node.className.orEmpty()
        return className.contains("EditText", ignoreCase = true) ||
            className.contains("AutoCompleteTextView", ignoreCase = true)
    }

    private fun classifyField(node: AssistStructure.ViewNode): FieldKind {
        // 1. Official Android Autofill hints (highest precision)
        val hints = node.autofillHints.orEmpty().map { it.lowercase() }
        if (hints.any { it.contains("password") }) return FieldKind.PASSWORD
        if (hints.any {
                it == View.AUTOFILL_HINT_USERNAME ||
                    it == View.AUTOFILL_HINT_EMAIL_ADDRESS ||
                    it == View.AUTOFILL_HINT_PHONE ||
                    it.contains("username") ||
                    it.contains("email") ||
                    it.contains("phone")
            }
        ) {
            return FieldKind.USERNAME
        }

        // 2. HTML input attributes (Chrome / WebView)
        val htmlType = htmlAttr(node, "type")?.lowercase()
        val htmlAuto = htmlAttr(node, "autocomplete")?.lowercase()
        if (htmlType == "password" || htmlAuto?.contains("password") == true) {
            return FieldKind.PASSWORD
        }
        if (htmlType == "email" ||
            htmlType == "tel" ||
            htmlAuto?.contains("username") == true ||
            htmlAuto?.contains("email") == true ||
            htmlAuto?.contains("tel") == true
        ) {
            return FieldKind.USERNAME
        }

        // 3. Android InputType variation flags
        val inputClass = node.inputType and InputType.TYPE_MASK_CLASS
        val variation = node.inputType and InputType.TYPE_MASK_VARIATION
        if (variation == InputType.TYPE_TEXT_VARIATION_PASSWORD ||
            variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD ||
            variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
        ) {
            return FieldKind.PASSWORD
        }
        if (inputClass == InputType.TYPE_CLASS_PHONE ||
            variation == InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS ||
            variation == InputType.TYPE_TEXT_VARIATION_WEB_EMAIL_ADDRESS
        ) {
            return FieldKind.USERNAME
        }

        // 4. Safe keyword fallback on editable text field IDs / hints
        val combinedMeta = listOfNotNull(
            node.idEntry,
            node.hint,
            htmlAttr(node, "name"),
            htmlAttr(node, "id"),
            htmlAttr(node, "placeholder"),
        ).joinToString(" ").lowercase()

        if (combinedMeta.contains("password") || combinedMeta.contains("passcode")) {
            return FieldKind.PASSWORD
        }
        if (combinedMeta.contains("username") ||
            combinedMeta.contains("email") ||
            combinedMeta.contains("e-mail") ||
            combinedMeta.contains("phone") ||
            combinedMeta.contains("mobile") ||
            combinedMeta.contains("account") ||
            combinedMeta.contains("identifier") ||
            combinedMeta.contains("login_id") ||
            combinedMeta.contains("user_id") ||
            combinedMeta.contains("userid")
        ) {
            return FieldKind.USERNAME
        }

        return FieldKind.OTHER
    }

    private fun isSearchOrOtpField(node: AssistStructure.ViewNode): Boolean {
        val htmlType = htmlAttr(node, "type")?.lowercase()
        if (htmlType == "search") return true
        val meta = listOfNotNull(
            node.idEntry,
            node.hint,
            htmlAttr(node, "name"),
            htmlAttr(node, "id"),
            htmlAttr(node, "placeholder"),
        ).joinToString(" ").lowercase()
        return meta.contains("search") ||
            meta.contains("captcha") ||
            meta.contains("otp") ||
            meta.contains("totp")
    }

    private fun htmlAttr(node: AssistStructure.ViewNode, key: String): String? {
        val attrs = node.htmlInfo?.attributes ?: return null
        for (pair in attrs) {
            if (pair.first.equals(key, ignoreCase = true)) {
                return pair.second
            }
        }
        return null
    }

    private fun extractTextValue(node: AssistStructure.ViewNode): String? {
        val afVal = node.autofillValue
        if (afVal != null && afVal.isText) {
            return afVal.textValue?.toString()
        }
        return node.text?.toString()
    }
}
