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
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The Android side of TrailerSaver: starts emulators/DroidDeck the way
 * ES-DE does (explicit intents with extras and content:// links), and
 * handles file permissions, battery state and installing updates.
 * Dart side: lib/platform/android_bridge.dart.
 */
class MainActivity : FlutterActivity() {
    private val folderRequestCode = 4711
    private var pendingFolder: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "trailersaver/android")
            .setMethodCallHandler { call, result ->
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
                            if (call.arguments == true) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(null)
                        }
                        "installApk" -> {
                            installApk(call.arguments as String)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: ActivityNotFoundException) {
                    result.error("not_found", "No Activity found to handle it (is the app installed?)", null)
                } catch (e: Exception) {
                    result.error("failed", e.message ?: e.toString(), null)
                }
            }
    }

    // ── Files ─────────────────────────────────────────────────────────────

    private fun hasFileAccess(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }

    private fun requestFileAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:$packageName"),
                    ),
                )
            } catch (e: Exception) {
                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            }
        } else {
            requestPermissions(
                arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.WRITE_EXTERNAL_STORAGE),
                4712,
            )
        }
    }

    private fun storageRoots(): List<String> {
        val roots = mutableListOf(Environment.getExternalStorageDirectory().absolutePath)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val sm = getSystemService(Context.STORAGE_SERVICE) as StorageManager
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
        for (perm in contentResolver.persistedUriPermissions) {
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
        startActivityForResult(intent, folderRequestCode)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != folderRequestCode) return
        val result = pendingFolder
        pendingFolder = null
        val uri = data?.data
        if (resultCode == Activity.RESULT_OK && uri != null) {
            try {
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (e: Exception) {
                contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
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
                    packageManager.getPackageInfo(p, PackageManager.PackageInfoFlags.of(0))
                } else {
                    @Suppress("DEPRECATION")
                    packageManager.getPackageInfo(p, 0)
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
            "provider" -> FileProvider.getUriForFile(this, "$packageName.files", File(text))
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
        startActivity(intent)
    }

    // ── Battery and updates ───────────────────────────────────────────────

    private fun isCharging(): Boolean {
        val status = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        return (status?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
    }

    private fun installApk(path: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")),
            )
            throw IllegalStateException(
                "Allow TrailerSaver to install apps (the switch that just opened), then press Update now again.",
            )
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.files", File(path))
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }
}
