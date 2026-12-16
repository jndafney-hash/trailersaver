package com.trailersaver.trailersaver

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** The app. Everything TrailerSaver-specific is in [AndroidChannel]. */
class MainActivity : FlutterActivity() {
    private var channel: AndroidChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = AndroidChannel(
            context = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger,
            activity = this,
            window = { window },
            quit = { finish() },
            isDream = false,
        )
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        channel?.onActivityResult(requestCode, resultCode, data)
    }
}
