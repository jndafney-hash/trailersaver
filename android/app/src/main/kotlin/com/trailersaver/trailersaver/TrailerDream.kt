package com.trailersaver.trailersaver

import android.service.dreams.DreamService
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * TrailerSaver as Android's screensaver ("Daydream"): Android starts it when
 * the device is idle (while charging or docked, Android's rule). It runs the
 * same Flutter app with `--play --dream`, so trailers start straight away;
 * any button stops it and Ⓐ starts the game on screen.
 */
class TrailerDream : DreamService() {
    private var engine: FlutterEngine? = null
    private var view: FlutterView? = null

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        isInteractive = true // buttons go to the player instead of just waking up
        isFullscreen = true
        isScreenBright = true

        val e = FlutterEngine(this)
        AndroidChannel(
            context = this,
            messenger = e.dartExecutor.binaryMessenger,
            activity = null,
            window = { window },
            quit = { finish() },
            isDream = true,
        )
        e.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
            listOf("--play", "--dream"),
        )
        val v = FlutterView(this)
        v.attachToFlutterEngine(e)
        v.isFocusable = true
        v.isFocusableInTouchMode = true
        setContentView(v)
        v.requestFocus()
        e.lifecycleChannel.appIsResumed()
        engine = e
        view = v
    }

    override fun onDetachedFromWindow() {
        engine?.lifecycleChannel?.appIsDetached()
        view?.detachFromFlutterEngine()
        engine?.destroy()
        engine = null
        view = null
        super.onDetachedFromWindow()
    }
}
