package com.lnjianlong.earstash

import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// audio_service requires the activity to provide its shared/cached
// FlutterEngine (see audio_service README "Custom Android activity").
// A plain FlutterActivity makes AudioService.init() throw
// "wrong or has not provided the correct FlutterEngine" on Android,
// which previously bricked startup on the splash screen.
class MainActivity : AudioServiceActivity() {
    private var webBridge: WebBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Bilibili/Xiaoyuzhou own-account login + in-page eval (earstash/web).
        // Session stays in the WebView; no cookie export.
        val bridge = WebBridge(this)
        webBridge = bridge
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WebBridge.CHANNEL)
            .setMethodCallHandler(bridge)
        // Large-screen detection for TV / car head units. Domestic
        // boxes often report NORMAL; the app has a manual override.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "earstash/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "formFactor") {
                    val uiMode = (getSystemService(Context.UI_MODE_SERVICE) as UiModeManager)
                        .currentModeType
                    result.success(
                        when {
                            uiMode == Configuration.UI_MODE_TYPE_TELEVISION ||
                                packageManager.hasSystemFeature("android.software.leanback") -> "tv"
                            uiMode == Configuration.UI_MODE_TYPE_CAR ||
                                packageManager.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE) -> "car"
                            else -> "normal"
                        }
                    )
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        webBridge?.onActivityResult(requestCode, resultCode)
    }
}
