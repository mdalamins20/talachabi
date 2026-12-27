package com.talachabi.talachabi

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.provider.Settings
import android.service.autofill.Dataset
import android.view.WindowManager
import android.view.autofill.AutofillId
import android.view.autofill.AutofillManager
import android.view.autofill.AutofillValue
import android.widget.RemoteViews
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.RequiresApi
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import com.talachabi.talachabi.autofill.PendingAutofillSaveHolder
import com.talachabi.talachabi.autofill.TalachabiAutofillService
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.system.exitProcess

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val SECURITY_CHANNEL = "com.talachabi/security"
        private const val AUTOFILL_CHANNEL = "com.talachabi/autofill"
        private const val QR_SCANNER_CHANNEL = "com.talachabi/qr_scanner"
    }

    private var pendingQrScanResult: MethodChannel.Result? = null
    private val qrScanLauncher = registerForActivityResult(ScanContract()) { scanResult ->
        val pending = pendingQrScanResult
        pendingQrScanResult = null
        pending?.success(scanResult.contents)
    }
    private val cameraPermissionLauncher = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            launchZxingQrScanner()
        } else {
            val pending = pendingQrScanResult
            pendingQrScanResult = null
            val permanentlyDenied = !ActivityCompat.shouldShowRequestPermissionRationale(
                this,
                Manifest.permission.CAMERA,
            )
            pending?.error(
                if (permanentlyDenied) "camera_permission_permanently_denied" else "camera_permission_denied",
                if (permanentlyDenied) {
                    "Camera permission is permanently denied. Enable Camera in Android App Settings."
                } else {
                    "Camera permission is required to scan QR codes."
                },
                null,
            )
        }
    }

    private fun launchZxingQrScanner() {
        try {
            val options = ScanOptions().apply {
                setCaptureActivity(TalachabiQrCaptureActivity::class.java)
                setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                setPrompt("")
                setBeepEnabled(false)
                setOrientationLocked(true)
                setBarcodeImageEnabled(false)
            }
            qrScanLauncher.launch(options)
        } catch (e: Exception) {
            val pending = pendingQrScanResult
            pendingQrScanResult = null
            pending?.error("scanner_launch_failed", e.message ?: "Could not open camera scanner", null)
        }
    }

    private data class ActiveFillRequest(
        val packageName: String,
        val appName: String?,
        val webDomain: String?,
        val isBrowser: Boolean,
        val usernameId: AutofillId?,
        val passwordId: AutofillId?,
    )

    private var autofillChannel: MethodChannel? = null
    private var activeFillRequest: ActiveFillRequest? = null
    private var hasPendingSaveIntent: Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Enable FLAG_SECURE by default on launch (blocks screenshots & recents preview).
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        captureAutofillIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (captureAutofillIntent(intent)) {
            val payload = consumePendingAutofillPayload()
            if (payload != null) {
                autofillChannel?.invokeMethod("onAutofillRequest", payload)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, SECURITY_CHANNEL).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "setSecureScreen" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        runOnUiThread {
                            try {
                                if (enabled) {
                                    window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                                } else {
                                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                                }
                            } catch (_: Exception) {
                                // Ignore if activity window is already tearing down.
                            }
                        }
                        result.success(true)
                    }

                    "copySensitiveToClipboard" -> {
                        val text = call.argument<String>("text") ?: ""
                        val clipboard =
                            getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                        if (clipboard == null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val clip = ClipData.newPlainText("Talachabi", text)
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            clip.description.extras = PersistableBundle().apply {
                                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                            }
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                            clip.description.extras = PersistableBundle().apply {
                                putBoolean("android.content.extra.IS_SENSITIVE", true)
                            }
                        }
                        clipboard.setPrimaryClip(clip)
                        result.success(true)
                    }

                    "clearClipboardIfMatches" -> {
                        val expected = call.argument<String>("expected") ?: ""
                        val clipboard =
                            getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
                        val clip = try {
                            clipboard?.primaryClip
                        } catch (_: Exception) {
                            null
                        }
                        val current = if (clip != null && clip.itemCount > 0) {
                            clip.getItemAt(0)?.text?.toString()
                        } else {
                            null
                        }
                        if (current != null && current == expected && clipboard != null) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                clipboard.clearPrimaryClip()
                            } else {
                                clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                            }
                        }
                        result.success(true)
                    }

                    "isDeviceCompromised" -> {
                        result.success(checkRootIndicators())
                    }

                    "getBootCount" -> {
                        val bootCount = try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                Settings.Global.getInt(contentResolver, Settings.Global.BOOT_COUNT, -1)
                            } else {
                                -1
                            }
                        } catch (_: Exception) {
                            -1
                        }
                        result.success(bootCount)
                    }

                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                // Never crash Android main thread on background/OEM security channel errors.
                result.success(false)
            }
        }

        autofillChannel = MethodChannel(messenger, AUTOFILL_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPendingAutofillRequest" -> {
                        result.success(consumePendingAutofillPayload())
                    }

                    "completeAutofillFill" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val username = call.argument<String>("username").orEmpty()
                        val password = call.argument<String>("password").orEmpty()
                        val title = call.argument<String>("title").orEmpty()
                        val ok = completeAutofillDataset(username, password, title)
                        result.success(ok)
                    }

                    "cancelAutofill" -> {
                        activeFillRequest = null
                        PendingAutofillSaveHolder.clear()
                        setResult(Activity.RESULT_CANCELED)
                        finish()
                        result.success(true)
                    }

                    "isAutofillServiceEnabled" -> {
                        val enabled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val afm = getSystemService(AutofillManager::class.java)
                            afm?.hasEnabledAutofillServices() == true
                        } else {
                            false
                        }
                        result.success(enabled)
                    }

                    "openAutofillSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            try {
                                val settingsIntent = Intent(
                                    Settings.ACTION_REQUEST_SET_AUTOFILL_SERVICE,
                                    Uri.parse("package:$packageName"),
                                )
                                startActivity(settingsIntent)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        } else {
                            result.success(false)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(messenger, QR_SCANNER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "scanQrCode" -> {
                    if (pendingQrScanResult != null) {
                        result.error("scanner_busy", "Scanner already active", null)
                        return@setMethodCallHandler
                    }
                    pendingQrScanResult = result
                    val hasCameraPerm = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.CAMERA,
                    ) == PackageManager.PERMISSION_GRANTED
                    if (hasCameraPerm) {
                        launchZxingQrScanner()
                    } else {
                        cameraPermissionLauncher.launch(Manifest.permission.CAMERA)
                    }
                }
                "openAppSettings" -> {
                    try {
                        val settingsIntent = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.parse("package:$packageName"),
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(settingsIntent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "$packageName/updater").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getAppInfo" -> {
                        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(
                                packageName,
                                PackageManager.PackageInfoFlags.of(0),
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }

                        val rawVersionCode: Long = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pkgInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            pkgInfo.versionCode.toLong()
                        }

                        val buildResId = resources.getIdentifier(
                            "talachabi_build_number",
                            "integer",
                            packageName,
                        )
                        val pureVersionCode: Long = if (buildResId != 0) {
                            try {
                                resources.getInteger(buildResId).toLong()
                            } catch (_: Exception) {
                                if (rawVersionCode >= 1000L) rawVersionCode % 1000L else rawVersionCode
                            }
                        } else {
                            if (rawVersionCode >= 1000L) rawVersionCode % 1000L else rawVersionCode
                        }

                        val abis = Build.SUPPORTED_ABIS?.toList().orEmpty()
                        val primaryAbi = abis.firstOrNull().orEmpty()

                        result.success(
                            mapOf(
                                "versionName" to (pkgInfo.versionName ?: "1.0.0"),
                                "versionCode" to pureVersionCode.toInt(),
                                "rawVersionCode" to rawVersionCode.toInt(),
                                "primaryAbi" to primaryAbi,
                                "supportedAbis" to abis,
                            ),
                        )
                    }

                    "canInstallPackages" -> {
                        val canInstall = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            packageManager.canRequestPackageInstalls()
                        } else {
                            true
                        }
                        result.success(canInstall)
                    }

                    "openInstallPermissionSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            try {
                                val intent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName"),
                                ).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                                result.success(true)
                            } catch (_: Exception) {
                                try {
                                    val fallback = Intent(
                                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                        Uri.parse("package:$packageName"),
                                    ).apply {
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    startActivity(fallback)
                                    result.success(true)
                                } catch (_: Exception) {
                                    result.success(false)
                                }
                            }
                        } else {
                            result.success(true)
                        }
                    }

                    "installApk" -> {
                        val filePath = call.argument<String>("filePath")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK file path is required.", null)
                            return@setMethodCallHandler
                        }
                        val apkFile = File(filePath)
                        if (!apkFile.exists() || !apkFile.isFile) {
                            result.error("FILE_NOT_FOUND", "APK file does not exist.", null)
                            return@setMethodCallHandler
                        }
                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.updater.provider",
                            apkFile,
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(installIntent)
                        result.success(true)
                    }

                    "exitApp" -> {
                        result.success(true)
                        runOnUiThread {
                            try {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                    finishAndRemoveTask()
                                } else {
                                    finishAffinity()
                                }
                            } catch (_: Exception) {
                                try {
                                    finishAffinity()
                                } catch (_: Exception) {
                                    // Best effort before exitProcess.
                                }
                            }
                            exitProcess(0)
                        }
                    }

                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("UPDATER_ERROR", e.message ?: "Unexpected updater error", null)
            }
        }
    }

    private fun captureAutofillIntent(intent: Intent?): Boolean {
        if (intent == null) return false
        when (intent.action) {
            TalachabiAutofillService.ACTION_AUTOFILL_FILL -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val pkg = intent.getStringExtra(TalachabiAutofillService.EXTRA_PACKAGE_NAME)
                        ?.trim()
                        .orEmpty()
                    val appName = intent.getStringExtra(TalachabiAutofillService.EXTRA_APP_NAME)
                        ?.trim()
                        ?.takeIf { it.isNotEmpty() }
                    val webDomain = intent.getStringExtra(TalachabiAutofillService.EXTRA_WEB_DOMAIN)
                        ?.trim()
                        ?.takeIf { it.isNotEmpty() }
                    val isBrowser = intent.getBooleanExtra(
                        TalachabiAutofillService.EXTRA_IS_BROWSER,
                        false,
                    )
                    val usernameId = parcelableAutofillId(
                        intent,
                        TalachabiAutofillService.EXTRA_USERNAME_ID,
                    )
                    val passwordId = parcelableAutofillId(
                        intent,
                        TalachabiAutofillService.EXTRA_PASSWORD_ID,
                    )
                    if (pkg.isNotEmpty() && (usernameId != null || passwordId != null)) {
                        activeFillRequest = ActiveFillRequest(
                            packageName = pkg,
                            appName = appName,
                            webDomain = webDomain,
                            isBrowser = isBrowser,
                            usernameId = usernameId,
                            passwordId = passwordId,
                        )
                        hasPendingSaveIntent = false
                        return true
                    }
                }
            }

            TalachabiAutofillService.ACTION_AUTOFILL_SAVE -> {
                activeFillRequest = null
                hasPendingSaveIntent = true
                return true
            }
        }
        return false
    }

    private fun consumePendingAutofillPayload(): Map<String, Any?>? {
        val fill = activeFillRequest
        if (fill != null) {
            return mapOf(
                "mode" to "fill",
                "packageName" to fill.packageName,
                "appName" to fill.appName,
                "webDomain" to fill.webDomain,
                "isBrowser" to fill.isBrowser,
                "hasUsernameField" to (fill.usernameId != null),
                "hasPasswordField" to (fill.passwordId != null),
            )
        }

        if (hasPendingSaveIntent) {
            hasPendingSaveIntent = false
            val saved = PendingAutofillSaveHolder.consume() ?: return null
            return mapOf(
                "mode" to "save",
                "packageName" to saved.packageName,
                "appName" to saved.appName,
                "webDomain" to saved.webDomain,
                "isBrowser" to saved.isBrowser,
                "username" to saved.username,
                "password" to saved.password,
            )
        }

        return null
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun completeAutofillDataset(
        username: String,
        password: String,
        title: String,
    ): Boolean {
        val req = activeFillRequest ?: return false
        activeFillRequest = null

        val presentation = RemoteViews(packageName, R.layout.autofill_item).apply {
            setTextViewText(R.id.autofill_title, title.ifEmpty { "Talachabi" })
            setTextViewText(R.id.autofill_subtitle, username)
        }

        @Suppress("DEPRECATION")
        val datasetBuilder = Dataset.Builder(presentation)
        var addedField = false
        if (req.usernameId != null && username.isNotEmpty()) {
            datasetBuilder.setValue(req.usernameId, AutofillValue.forText(username))
            addedField = true
        }
        if (req.passwordId != null && password.isNotEmpty()) {
            datasetBuilder.setValue(req.passwordId, AutofillValue.forText(password))
            addedField = true
        }
        if (!addedField) {
            setResult(Activity.RESULT_CANCELED)
            finish()
            return false
        }

        val replyIntent = Intent().apply {
            putExtra(AutofillManager.EXTRA_AUTHENTICATION_RESULT, datasetBuilder.build())
        }
        setResult(Activity.RESULT_OK, replyIntent)
        finish()
        return true
    }

    @RequiresApi(Build.VERSION_CODES.O)
    @Suppress("DEPRECATION")
    private fun parcelableAutofillId(intent: Intent, key: String): AutofillId? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(key, AutofillId::class.java)
        } else {
            intent.getParcelableExtra(key)
        }
    }

    /**
     * Lightweight, non-blocking root indicator check (Spec Section 3.3: warn only, never block).
     */
    private fun checkRootIndicators(): Boolean {
        val buildTags = Build.TAGS
        if (buildTags != null && buildTags.contains("test-keys")) {
            return true
        }
        val suspiciousPaths = arrayOf(
            "/system/app/Superuser.apk",
            "/sbin/su",
            "/system/bin/su",
            "/system/xbin/su",
            "/data/local/xbin/su",
            "/data/local/bin/su",
            "/system/sd/xbin/su",
            "/su/bin/su"
        )
        return suspiciousPaths.any { File(it).exists() }
    }
}
