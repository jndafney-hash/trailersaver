package com.trailersaver.trailersaver

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.Settings
import android.view.Window
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The Android side of TrailerSaver, shared by the app (MainActivity) and the
 * screensaver (TrailerDream): starts emulators/DroidDeck the way ES-DE does
 * (explicit intents with extras and content:// links), and handles file
 * permissions, battery state, the screen timeout and installing updates.
 * Dart side: lib/platform/android_bridge.dart.
 */
class AndroidChannel(
    private val context: Context,
    messenger: BinaryMessenger,
    /** The app's activity (null in the screensaver). */
    private val activity: Activity?,
    private val window: () -> Window?,
    /** Closes TrailerSaver (the app or the screensaver). */
    private val quit: () -> Unit,
    private val isDream: Boolean,
) {
    private val folderRequestCode = 4711
    private var pendingFolder: MethodChannel.Result? = null
    private val packageName = context.packageName

    init {
        MethodChannel(messenger, "trailersaver/android").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "hasFileAccess" -> result.success(hasFileAccess())
                    "requestFileAccess" -> {
                        requestFileAccess()
                        result.success(null)
                    }
                    "storageRoots" -> result.success(storageRoots())
                    "installedPackages" -> result.success(installed(call.arguments as List<*>))
                    "launch" -> {
                        launch(call.arguments as Map<*, *>)
                        result.success(null)
                    }
                    "hasFolderAccess" -> result.success(treeFor(call.arguments as String) != null)
                    "requestFolderAccess" -> requestFolder(call.arguments as String, result)
                    "isCharging" -> result.success(isCharging())
                    "keepScreenOn" -> {
                        val w = window()
                        if (call.arguments == true) {
                            w?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            w?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(null)
                    }
                    "installApk" -> {
                        installApk(call.arguments as String)
                        result.success(null)
                    }
                    "isDream" -> result.success(isDream)
                    "quit" -> {
                        quit()
                        result.success(null)
                    }
                    "screensaverInfo" -> result.success(screensaverInfo())
                    "openScreensaverSettings" -> {
                        openScreensaverSettings()
                        result.success(null)
                    }
                    "setScreenTimeout" -> result.success(setScreenTimeout((call.arguments as Number).toInt()))
                    else -> result.notImplemented()
                }
            } catch (e: ActivityNotFoundException) {
                result.error("not_found", "No Activity found to handle it (is the app installed?)", null)
            } catch (e: Exception) {
                result.error("failed", e.message ?: e.toString(), null)
            }
        }
    }

    /** Opens a settings page (from the screensaver too, so in a new task). */
    private fun start(intent: Intent) {
        if (activity == null) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        (activity ?: context).startActivity(intent)
    }

    // ── Screensaver ───────────────────────────────────────────────────────

    /**
     * Android's screensaver settings as far as an app can read them: whether
     * screensavers are on, whether TrailerSaver is the chosen one, and the
     * screen timeout (minutes). Unknown values are left out.
     */
    private fun screensaverInfo(): Map<String, Any> {
        val info = mutableMapOf<String, Any>()
        val cr = context.contentResolver
        try {
            info["enabled"] = Settings.Secure.getInt(cr, "screensaver_enabled") == 1
        } catch (e: Exception) {
        }
        try {
            val chosen = Settings.Secure.getString(cr, "screensaver_components")
            if (chosen != null) info["chosen"] = chosen.contains(packageName)
        } catch (e: Exception) {
        }
        try {
            info["timeoutMs"] = Settings.System.getInt(cr, Settings.System.SCREEN_OFF_TIMEOUT)
        } catch (e: Exception) {
        }
        info["canWrite"] = Settings.System.canWrite(context)
        return info
    }

    private fun openScreensaverSettings() {
        try {
            start(Intent(Settings.ACTION_DREAM_SETTINGS))
        } catch (e: ActivityNotFoundException) {
            start(Intent(Settings.ACTION_DISPLAY_SETTINGS))
        }
    }

    /**
     * Sets how long the screen stays on when idle (Android starts the
     * screensaver then). Needs "Modify system settings"; without it, opens
     * that page and returns false.
     */
    private fun setScreenTimeout(minutes: Int): Boolean {
        if (!Settings.System.canWrite(context)) {
            start(Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, Uri.parse("package:$packageName")))
            return false
        }
        return Settings.System.putInt(
            context.contentResolver,
            Settings.System.SCREEN_OFF_TIMEOUT,
            minutes * 60 * 1000,
        )
    }

    // ── Files ─────────────────────────────────────────────────────────────

    private fun hasFileAccess(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            context.checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }

    private fun requestFileAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                start(
                    Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:$packageName"),
                    ),
                )
            } catch (e: Exception) {
                start(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            }
        } else {
            activity?.requestPermissions(
                arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.WRITE_EXTERNAL_STORAGE),
                4712,
            )
        }
    }

    private fun storageRoots(): List<String> {
        val roots = mutableListOf(Environment.getExternalStorageDirectory().absolutePath)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val sm = context.getSystemService(Context.STORAGE_SERVICE) as StorageManager
            for (volume in sm.storageVolumes) {
                val dir = volume.directory?.absolutePath
                if (dir != null && dir !in roots) roots.add(dir)
            }
        } else {
            File("/storage").listFiles()?.forEach { f ->
                if (f.isDirectory && f.name != "emulated" && f.name != "self" && f.canRead()) {
                    roots.add(f.absolutePath)
                }
            }
        }
        return roots
    }

    /** Storage-access document id for a path: primary:ROMs/snes/x.zip or ABCD-1234:ROMs/... */
    private fun docIdFor(path: String): String {
        val primary = Environment.getExternalStorageDirectory().absolutePath
        if (path == primary || path.startsWith("$primary/")) {
            return "primary:" + path.removePrefix(primary).trimStart('/')
        }
        val parts = path.removePrefix("/storage/").split('/', limit = 2)
        return parts[0] + ":" + (if (parts.size > 1) parts[1] else "")
    }

    /** A storage-access grant the user gave that covers [path], if any. */
    private fun treeFor(path: String): Uri? {
        val doc = docIdFor(path)
        for (perm in context.contentResolver.persistedUriPermissions) {
            if (!perm.isReadPermission) continue
            val treeId = try {
                DocumentsContract.getTreeDocumentId(perm.uri)
            } catch (e: Exception) {
                continue
            }
            val covers = doc == treeId || doc.startsWith("$treeId/") ||
                (treeId.endsWith(":") && doc.startsWith(treeId))
            if (covers) return perm.uri
        }
        return null
    }

    private fun requestFolder(path: String, result: MethodChannel.Result) {
        val activity = activity ?: return result.success(false)
        pendingFolder?.success(false)
        pendingFolder = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        intent.addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            intent.putExtra(
                DocumentsContract.EXTRA_INITIAL_URI,
                DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", docIdFor(path)),
            )
        }
        @Suppress("DEPRECATION")
        activity.startActivityForResult(intent, folderRequestCode)
    }

    /** Forwarded by MainActivity. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != folderRequestCode) return
        val result = pendingFolder
        pendingFolder = null
        val uri = data?.data
        if (resultCode == Activity.RESULT_OK && uri != null) {
            try {
                context.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (e: Exception) {
                context.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            result?.success(true)
        } else {
            result?.success(false)
        }
    }

    // ── Launching ─────────────────────────────────────────────────────────

    private fun installed(packages: List<*>): List<String> =
        packages.filterIsInstance<String>().filter { p ->
            try {
                if (Build.VERSION.SDK_INT >= 33) {
                    context.packageManager.getPackageInfo(p, PackageManager.PackageInfoFlags.of(0))
                } else {
                    @Suppress("DEPRECATION")
                    context.packageManager.getPackageInfo(p, 0)
                }
                true
            } catch (e: PackageManager.NameNotFoundException) {
                false
            }
        }

    /** A value from Dart: plain text, or a file to share as a content:// link. */
    private fun toUri(value: Map<*, *>): Uri {
        val text = value["value"] as String
        return when (value["kind"]) {
            "provider" -> FileProvider.getUriForFile(context, "$packageName.files", File(text))
            "saf" -> {
                val tree = treeFor(text)
                    ?: throw IllegalStateException(
                        "This emulator needs folder access to your ROMs. Allow it in TrailerSaver's settings.",
                    )
                DocumentsContract.buildDocumentUriUsingTree(tree, docIdFor(text))
            }
            else -> Uri.parse(text)
        }
    }

    private fun launch(args: Map<*, *>) {
        val intent = Intent()
        (args["component"] as String?)?.let { c ->
            val pkg = c.substringBefore('/')
            var cls = c.substringAfter('/')
            if (cls.startsWith(".")) cls = pkg + cls
            intent.component = ComponentName(pkg, cls)
        }
        (args["action"] as String?)?.let { intent.action = it }
        (args["categories"] as List<*>?)?.filterIsInstance<String>()?.forEach { intent.addCategory(it) }

        val shared = mutableListOf<Uri>()
        val mime = args["mimeType"] as String?
        val data = (args["data"] as Map<*, *>?)?.let { toUri(it) }
        if (data != null) {
            if (data.scheme == "content") shared.add(data)
            if (mime != null) intent.setDataAndType(data, mime) else intent.data = data
        } else if (mime != null) {
            intent.type = mime
        }

        (args["extras"] as Map<*, *>?)?.forEach { (k, v) ->
            val key = k as String
            val extra = v as Map<*, *>
            when (extra["type"]) {
                "bool" -> intent.putExtra(key, extra["value"] as Boolean)
                "int" -> intent.putExtra(key, (extra["value"] as Number).toInt())
                "array" -> intent.putExtra(key, (extra["value"] as List<*>).map { it.toString() }.toTypedArray())
                else -> {
                    val value = extra["value"] as Map<*, *>
                    if (value["kind"] == "text") {
                        intent.putExtra(key, value["value"] as String)
                    } else {
                        val uri = toUri(value)
                        shared.add(uri)
                        intent.putExtra(key, uri.toString())
                    }
                }
            }
        }

        val flags = (args["flags"] as List<*>?)?.filterIsInstance<String>() ?: emptyList()
        // Own task: the game doesn't vanish when TrailerSaver closes.
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if ("clearTask" in flags) intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TASK)
        if ("clearTop" in flags) intent.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP)
        if ("noHistory" in flags) intent.addFlags(Intent.FLAG_ACTIVITY_NO_HISTORY)
        if (shared.isNotEmpty()) {
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            val clip = ClipData.newRawUri("", shared[0])
            for (u in shared.drop(1)) clip.addItem(ClipData.Item(u))
            intent.clipData = clip
        }
        context.startActivity(intent)
    }

    // ── Battery and updates ───────────────────────────────────────────────

    private fun isCharging(): Boolean {
        val status = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        return (status?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
    }

    private fun installApk(path: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !context.packageManager.canRequestPackageInstalls()) {
            start(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
            )
            throw IllegalStateException(
                "Allow TrailerSaver to install apps (the switch that just opened), then press Update now again.",
            )
        }
        val uri = FileProvider.getUriForFile(context, "$packageName.files", File(path))
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }
}
