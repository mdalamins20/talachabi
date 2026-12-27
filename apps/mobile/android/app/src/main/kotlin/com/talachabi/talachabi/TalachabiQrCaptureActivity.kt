package com.talachabi.talachabi

import android.content.pm.PackageManager
import android.os.Bundle
import android.view.View
import android.view.ViewOutlineProvider
import android.widget.FrameLayout
import android.widget.TextView
import com.journeyapps.barcodescanner.CaptureActivity
import com.journeyapps.barcodescanner.DecoratedBarcodeView

/**
 * Custom portrait Talachabi QR Scanner Activity where ONLY a crisp 248x248dp
 * rounded square shows the live camera feed and the rest of the screen is
 * Talachabi's clean dark-navy UI.
 */
class TalachabiQrCaptureActivity : CaptureActivity() {
    private var barcodeView: DecoratedBarcodeView? = null
    private var torchEnabled = false

    override fun initializeContent(): DecoratedBarcodeView {
        setContentView(R.layout.activity_talachabi_qr_capture)
        val scanner = findViewById<DecoratedBarcodeView>(R.id.zxing_barcode_scanner)
        barcodeView = scanner
        scanner.statusView?.visibility = View.GONE
        scanner.viewFinder?.visibility = View.GONE
        scanner.viewFinder?.setLaserVisibility(false)

        findViewById<FrameLayout>(R.id.qr_camera_box)?.apply {
            outlineProvider = ViewOutlineProvider.BACKGROUND
            clipToOutline = true
        }

        findViewById<View>(R.id.btn_qr_close)?.setOnClickListener {
            finish()
        }
        findViewById<View>(R.id.btn_qr_cancel_paste)?.setOnClickListener {
            finish()
        }

        val torchBtn = findViewById<TextView>(R.id.btn_qr_torch)
        val hasFlash = packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_FLASH)
        if (!hasFlash) {
            torchBtn?.visibility = View.INVISIBLE
        } else {
            torchBtn?.setOnClickListener {
                torchEnabled = !torchEnabled
                try {
                    if (torchEnabled) {
                        scanner.setTorchOn()
                        torchBtn.text = "Flash ON"
                    } else {
                        scanner.setTorchOff()
                        torchBtn.text = "Flash"
                    }
                } catch (_: Exception) {
                    torchEnabled = false
                    torchBtn.text = "Flash"
                }
            }
        }
        return scanner
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        @Suppress("DEPRECATION")
        window.statusBarColor = 0xFF0E1116.toInt()
        @Suppress("DEPRECATION")
        window.navigationBarColor = 0xFF0E1116.toInt()
    }
}
