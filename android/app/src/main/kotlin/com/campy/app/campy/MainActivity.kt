package com.campy.app.campy

import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "campy/native"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "toast" -> {
                        val message = call.arguments as? String
                        if (message != null) {
                            Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
