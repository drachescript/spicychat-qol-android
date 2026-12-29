package uk.drache.spicychatqol

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Base64
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    private var pendingSpicyChatLink: String? = null
    private var linkChannel: MethodChannel? = null

    private fun acceptLink(intent: Intent?) {
        val raw = when (intent?.action) {
            Intent.ACTION_VIEW -> intent.dataString
            Intent.ACTION_SEND -> if (intent.type == "text/plain") intent.getStringExtra(Intent.EXTRA_TEXT) else null
            else -> null
        }?.trim() ?: return
        if (raw.length > 2048 || raw.any { it.isWhitespace() || it.isISOControl() }) return
        val uri = try { java.net.URI(raw) } catch (_: Exception) { return }
        if (uri.scheme != "https" || uri.host !in setOf("spicychat.ai", "www.spicychat.ai") ||
            uri.userInfo != null || uri.port != -1 || uri.rawQuery != null || uri.rawFragment != null) return
        val path = uri.rawPath.orEmpty()
        if (!path.matches(Regex("^/(?:chats/?|(?:chat|chatbot|creator|profile|lorebook|rulebook)/[A-Za-z0-9_@-]+(?:/[A-Za-z0-9_@-]+)?/?)?$"))) return
        pendingSpicyChatLink = raw
        linkChannel?.invokeMethod("linkAvailable", null)
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        acceptLink(intent)
    }

    // DS_ANDROID_033_PRIVATE_ENGINE_V1: no worker until quota/export is used.
    private var qolPrivateStorage: QolPrivateStorage? = null
    private val chatDraftVault by lazy { ChatDraftVault(applicationContext) }
    private val privateSyncVault by lazy { PrivateSyncVault(applicationContext) }
    private val privateSyncExecutor = java.util.concurrent.ThreadPoolExecutor(1, 1, 10L, java.util.concurrent.TimeUnit.SECONDS, java.util.concurrent.ArrayBlockingQueue<Runnable>(2))

    override fun onDestroy() {
        privateSyncExecutor.shutdown()
        qolPrivateStorage?.shutdown()
        qolPrivateStorage = null
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    override fun onTrimMemory(level: Int) {
        if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW) {
            qolPrivateStorage?.trimIfIdle()
        }
        super.onTrimMemory(level)
    }

    @Suppress("DEPRECATION")
    private fun saveStagedChatExport(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        val stageName = call.argument<String>("stageName").orEmpty()
        val file = if (stageName.matches(Regex("qol-export-stream-[0-9a-f]{32}\\.pending"))) stagedExportFile(stageName)?.takeIf { it.canonicalFile.parentFile == cacheDir.canonicalFile } else null
        val bytes = call.argument<Number>("bytes")?.toLong() ?: 0L
        val hex = call.argument<String>("sha256").orEmpty()
        if (file == null || bytes != file.length() || !hex.matches(Regex("[0-9a-f]{64}"))) {
            file?.delete()
            result.success(mapOf("ok" to false, "error" to "invalid-stream-stage")); return
        }
        if (interruptedExportPending() || pendingVerifiedExportResult != null || pendingVerifiedExportFile != null || verifiedExportWriteInProgress || pendingDiagnosticExportResult != null) {
            file.delete(); result.success(mapOf("ok" to false, "error" to "save-busy")); return
        }
        val filename = call.argument<String>("filename").orEmpty().replace(Regex("[^A-Za-z0-9._ -]"), "_").trim().take(140).ifEmpty { "chat-export.json" }
        val requestedMime = call.argument<String>("mimeType").orEmpty().substringBefore(';').trim()
        val mime = if (requestedMime.matches(Regex("^[A-Za-z0-9.+-]+/[A-Za-z0-9.+-]+$"))) requestedMime else "application/octet-stream"
        val originalDigest = ByteArray(32) { i -> hex.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
        verifiedExportWriteInProgress = true
        try {
            Thread({
                val valid = try {
                    val digest = MessageDigest.getInstance("SHA-256")
                    var read = 0L
                    file.inputStream().use { input ->
                        val buffer = ByteArray(65536)
                        while (true) {
                            val n = input.read(buffer)
                            if (n < 0) break
                            if (n == 0) continue
                            read += n
                            if (read > bytes) throw java.io.IOException("Stage changed")
                            digest.update(buffer, 0, n)
                        }
                    }
                    read == bytes && MessageDigest.isEqual(originalDigest, digest.digest())
                } catch (_: Exception) { false }
                runOnUiThread {
                    verifiedExportWriteInProgress = false
                    if (!valid || isFinishing || isDestroyed) {
                        file.delete(); result.success(mapOf("ok" to false, "error" to "stream-stage-unverified"))
                    } else {
                        pendingVerifiedExportFile = file
                        pendingVerifiedExportDigest = originalDigest
                        pendingVerifiedExportName = filename
                        pendingVerifiedExportResult = result
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(Intent.EXTRA_TITLE, filename)
                        }
                        try { startActivityForResult(intent, verifiedExportRequestCode) }
                        catch (_: Exception) {
                            pendingVerifiedExportFile = null; pendingVerifiedExportDigest = null
                            pendingVerifiedExportName = ""; pendingVerifiedExportResult = null
                            file.delete(); result.success(mapOf("ok" to false, "error" to "picker-failed"))
                        }
                    }
                }
            }, "qol-verify-stream-stage").start()
        } catch (_: Exception) {
            verifiedExportWriteInProgress = false; file.delete()
            result.success(mapOf("ok" to false, "error" to "stage-worker-failed"))
        }
    }

    private val appInfoChannel = "uk.drache.spicychatqol/app_info"
    private val microphonePermissionRequestCode = 4021
    private var pendingMicrophonePermissionResult: MethodChannel.Result? = null
    // Native text export is verified by reading the written Storage Access
    // Framework document back before success is reported to Flutter.
    private val diagnosticExportRequestCode = 4718
    private var pendingDiagnosticExportResult: MethodChannel.Result? = null
    private var pendingDiagnosticExportBytes: ByteArray? = null
    // DS_ANDROID_V062_VERIFIED_EXPORT: one in-flight SAF document request at a time.
    private val verifiedExportRequestCode = 4719
    private var pendingVerifiedExportResult: MethodChannel.Result? = null
    private var pendingVerifiedExportFile: File? = null
    private var pendingVerifiedExportDigest: ByteArray? = null
    private var pendingVerifiedExportName = ""
    private val exportRecoveryPrefs by lazy { getSharedPreferences("qol_export_recovery_v1", MODE_PRIVATE) }
    private val exportRecoveryDir by lazy { File(noBackupFilesDir, "qol_export_recovery_v1") }
    private fun interruptedExportPending(): Boolean = exportRecoveryPrefs.contains("stage")
    private fun retainedExportFile(name: String): File? {
        if (exportRecoveryPrefs.getString("stage", null) != name ||
            !name.matches(Regex("qol-export-[A-Za-z0-9_-]+\\.pending"))) return null
        val file = File(exportRecoveryDir, name)
        return if (file.isFile && file.canonicalFile.parentFile == exportRecoveryDir.canonicalFile &&
            file.length() in 1L..(256L * 1024 * 1024)) file else null
    }
    // Admit a durable private source before writing any provider bytes.
    // The original destination is never overwritten on automatic recovery.
    private fun retainExportSource(staged: File, digest: ByteArray, name: String): File {
        if (interruptedExportPending()) {
            retainedExportFile(staged.name)?.takeIf { it.canonicalFile == staged.canonicalFile }?.let { return it }
            if (exportRecoveryPrefs.getString("stage", null) == staged.name &&
                staged.canonicalFile.parentFile == cacheDir.canonicalFile) {
                val target = File(exportRecoveryDir, staged.name)
                if (!target.exists() && staged.renameTo(target)) return target
            }
            throw java.io.IOException("Another export needs recovery")
        }
        if (!exportRecoveryDir.isDirectory && !exportRecoveryDir.mkdirs()) {
            throw java.io.IOException("Recovery storage unavailable")
        }
        val target = File(exportRecoveryDir, staged.name)
        if (target.exists() || !exportRecoveryPrefs.edit()
            .putString("stage", staged.name).putString("name", name)
            .putString("digest", Base64.encodeToString(digest, Base64.NO_WRAP)).commit()) {
            throw java.io.IOException("Could not record export recovery")
        }
        if (!staged.renameTo(target)) {
            exportRecoveryPrefs.edit().clear().commit()
            throw java.io.IOException("Could not retain export source")
        }
        return target
    }
    private fun clearRetainedExport(file: File?) {
        if (file != null && file.exists() && !file.delete()) return
        exportRecoveryPrefs.edit().clear().commit()
    }
    @Suppress("DEPRECATION")
    private fun offerInterruptedExportRecovery() {
        if (!interruptedExportPending() || pendingVerifiedExportFile != null ||
            verifiedExportWriteInProgress || isFinishing || isDestroyed) return
        val stage = exportRecoveryPrefs.getString("stage", "").orEmpty()
        val file = retainedExportFile(stage) ?: stagedExportFile(stage)
        val digest = try { Base64.decode(exportRecoveryPrefs.getString("digest", ""), Base64.DEFAULT) }
            catch (_: Exception) { ByteArray(0) }
        val canRetry = file != null && digest.size == 32
        val dialog = android.app.AlertDialog.Builder(this)
            .setTitle("Interrupted QoL export")
            .setMessage("A previous export was not confirmed. Its destination may contain an incomplete file. Choose a fresh destination to retry, or discard the retained private source. Existing destination files are not changed automatically.")
            .setNeutralButton("Keep for later", null)
            .setNegativeButton("Discard retained source") { _, _ -> clearRetainedExport(file) }
        if (canRetry) dialog.setPositiveButton("Retry to new file") { _, _ ->
            val name = exportRecoveryPrefs.getString("name", "chat-export.json").orEmpty()
            pendingVerifiedExportFile = file
            pendingVerifiedExportDigest = digest
            pendingVerifiedExportName = name
            try {
                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/octet-stream"
                    putExtra(Intent.EXTRA_TITLE, name)
                }, verifiedExportRequestCode)
            } catch (_: Exception) {
                pendingVerifiedExportFile = null
                pendingVerifiedExportDigest = null
                pendingVerifiedExportName = ""
            }
        }
        dialog.show()
    }

    // DS_ANDROID_V063_EXPORT_WORKER: keep duplicate saves blocked until I/O finishes.
    @Volatile private var verifiedExportWriteInProgress = false


    // DS_ANDROID_STAGED_EXPORT_V2: Android may reclaim this Activity while SAF
    // owns the screen. Retain only an app-private file reference in saved state.
    // Never retry a write without a matching Activity result from the picker.
    private fun stagedExportFile(name: String?): File? {
        if (name == null || !name.matches(Regex("qol-export-[A-Za-z0-9_-]+\\.pending"))) return null
        retainedExportFile(name)?.let { return it }
        val file = File(cacheDir, name)
        return if (file.isFile && file.canonicalFile.parentFile == cacheDir.canonicalFile &&
            file.length() in 1L..(256L * 1024 * 1024)) file else null
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        try {
            pendingVerifiedExportFile = stagedExportFile(savedInstanceState?.getString("qolExportStageV2"))
            pendingVerifiedExportName = savedInstanceState?.getString("qolExportNameV2").orEmpty()
            pendingVerifiedExportDigest = savedInstanceState?.getByteArray("qolExportDigestV2")
            if (pendingVerifiedExportDigest?.size != 32) pendingVerifiedExportFile = null
        } catch (_: Exception) { pendingVerifiedExportFile = null }
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) acceptLink(intent)
        window.decorView.post { offerInterruptedExportRecovery() }
    }

    override fun onSaveInstanceState(outState: android.os.Bundle) {
        pendingVerifiedExportFile?.let { outState.putString("qolExportStageV2", it.name) }
        outState.putString("qolExportNameV2", pendingVerifiedExportName)
        outState.putByteArray("qolExportDigestV2", pendingVerifiedExportDigest)
        super.onSaveInstanceState(outState)
    }

    private fun finishStagedExport(reply: MethodChannel.Result?, outcome: Map<String, Any>) {
        if (reply != null) {
            reply.success(outcome)
        } else {
            // The originating Flutter/JS request no longer exists. Do not mark
            // any QoL history exported or otherwise fabricate a bridge result.
            android.util.Log.i("QolNativeExport", "Restored picker result: verified=${outcome["verified"] == true}; bytes=${outcome["bytes"] ?: 0}")
            if (outcome["canceled"] != true) {
                android.widget.Toast.makeText(this,
                    if (outcome["verified"] == true) "Recovered export saved and verified."
                    else "Interrupted export was not verified. Please export again.",
                    android.widget.Toast.LENGTH_LONG).show()
            }
        }
    }

    // DS_ANDROID_031_RELIABILITY_V1: bounded native surface evidence, not a crash detector.
    private fun sampleWebViewSurface(redraw: Boolean, result: MethodChannel.Result) {
        val candidates = mutableListOf<android.webkit.WebView>()
        val pending = java.util.ArrayDeque<android.view.View>()
        pending.add(window.decorView)
        var visited = 0
        while (pending.isNotEmpty() && visited < 512) {
            val view = pending.removeFirst()
            visited++
            if (view is android.webkit.WebView && view.isAttachedToWindow &&
                view.isShown && view.windowVisibility == android.view.View.VISIBLE) {
                candidates.add(view)
            }
            if (view is android.view.ViewGroup) {
                for (i in 0 until view.childCount) pending.add(view.getChildAt(i))
            }
        }
        if (candidates.size != 1 || pending.isNotEmpty()) {
            result.success(mapOf("available" to false, "candidates" to candidates.size,
                "traversalLimited" to pending.isNotEmpty(), "redrawRequested" to false))
            return
        }
        val view = candidates.single()
        val rect = android.graphics.Rect()
        val visible = view.getGlobalVisibleRect(rect)
        val sample = mutableMapOf<String, Any>(
            "available" to true, "widthPx" to view.width, "heightPx" to view.height,
            "measuredWidthPx" to view.measuredWidth, "measuredHeightPx" to view.measuredHeight,
            "attached" to view.isAttachedToWindow, "shown" to view.isShown,
            "globalVisible" to visible, "visibleWidthPx" to rect.width(),
            "visibleHeightPx" to rect.height(), "windowVisibility" to view.windowVisibility,
            "hardwareAccelerated" to view.isHardwareAccelerated, "redrawRequested" to redraw)
        if (redraw) {
            view.requestLayout()
            view.invalidate()
        }
        // A visual-state callback indicates Chromium has reached a drawable state,
        // not that the compositor actually displayed pixels. Never recreate here.
        val handler = android.os.Handler(android.os.Looper.getMainLooper())
        var finished = false
        fun finish(state: String) {
            if (finished) return
            finished = true
            sample["visualState"] = state
            result.success(sample)
        }
        handler.postDelayed({ finish("timeout") }, 1600L)
        try {
            view.postVisualStateCallback(android.os.SystemClock.uptimeMillis(),
                object : android.webkit.WebView.VisualStateCallback() {
                    override fun onComplete(requestId: Long) {
                        finish(if (view.isAttachedToWindow) "callback" else "detached")
                    }
                })
        } catch (_: Exception) { finish("unavailable") }
    }

    @Suppress("DEPRECATION")
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        linkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uk.drache.spicychatqol/links").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "takePendingLink" -> { val link = pendingSpicyChatLink; pendingSpicyChatLink = null; result.success(link) }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            appInfoChannel,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "chatDraftVault" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) { result.success(mapOf("ok" to false)); return@setMethodCallHandler }
                    try { privateSyncExecutor.execute {
                        val reply = try { chatDraftVault.run(args) } catch (_: Exception) { mapOf("ok" to false) }
                        runOnUiThread { result.success(reply) }
                    } } catch (_: java.util.concurrent.RejectedExecutionException) { result.success(mapOf("ok" to false)) }
                }
                "privateSyncVault" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) { result.success(mapOf("ok" to false)); return@setMethodCallHandler }
                    try { privateSyncExecutor.execute {
                        val reply = try { privateSyncVault.run(args) } catch (_: Exception) { mapOf("ok" to false) }
                        runOnUiThread { result.success(reply) }
                    } } catch (_: java.util.concurrent.RejectedExecutionException) { result.success(mapOf("ok" to false)) }
                }
                "sampleWebViewSurface" -> {
                    try {
                        sampleWebViewSurface(call.argument<Boolean>("redraw") == true, result)
                    } catch (_: Exception) {
                        result.success(mapOf("available" to false, "reason" to "native-probe-failed"))
                    }
                }
                "getLorebookJobDirectory" -> {
                    result.success(File(noBackupFilesDir, "qol_lorebook_jobs_v1").path)
                }
                // DS_ANDROID_STORAGE_PRESSURE_V1: no traces or descriptions;
                // numeric exit details only, and only this app's main process.
                "getRecentAppExitReasons" -> {
                    try {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
                            result.success(emptyList<Map<String, Any>>())
                        } else {
                            val manager = getSystemService(android.app.ActivityManager::class.java)
                            val exits = manager?.getHistoricalProcessExitReasons(packageName, 0, 8)
                                ?: emptyList()
                            val rows = exits.filter { it.processName == packageName }
                                .take(5).map { info ->
                                    mapOf("processName" to info.processName,
                                        "pid" to info.pid, "timestampMs" to info.timestamp,
                                        "reason" to info.reason, "status" to info.status,
                                        "importance" to info.importance, "pssKb" to info.pss,
                                        "rssKb" to info.rss)
                                }
                            result.success(rows)
                        }
                    } catch (_: Exception) {
                        result.success(emptyList<Map<String, Any>>())
                    }
                }

                "getAppInfo" -> {
                    try {
                        val packageInfo = packageManager.getPackageInfo(
                            packageName,
                            0,
                        )

                        val versionCode = if (
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.P
                        ) {
                            packageInfo.longVersionCode
                        } else {
                            packageInfo.versionCode.toLong()
                        }

                        result.success(
                            mapOf(
                                "versionName" to (packageInfo.versionName ?: "unknown"),
                                "versionCode" to versionCode,
                            ),
                        )
                    } catch (error: Exception) {
                        result.error(
                            "APP_INFO_FAILED",
                            "Could not read installed package information.",
                            error.message,
                        )
                    }
                }

                "hasMicrophonePermission" -> {
                    result.success(hasMicrophonePermission())
                }

                "requestMicrophonePermission" -> {
                    if (hasMicrophonePermission()) {
                        result.success(true)
                        return@setMethodCallHandler
                    }

                    if (pendingMicrophonePermissionResult != null) {
                        result.error(
                            "MICROPHONE_PERMISSION_BUSY",
                            "A microphone permission request is already active.",
                            null,
                        )
                        return@setMethodCallHandler
                    }

                    pendingMicrophonePermissionResult = result
                    requestPermissions(
                        arrayOf(Manifest.permission.RECORD_AUDIO),
                        microphonePermissionRequestCode,
                    )
                }

                "exportDiagnosticLog" -> {
                    if (pendingDiagnosticExportResult != null) {
                        result.error("LOG_EXPORT_BUSY", "Another App Log export is in progress.", null)
                        return@setMethodCallHandler
                    }
                    val content = call.argument<String>("content").orEmpty()
                    val bytes = content.toByteArray(Charsets.UTF_8)
                    if (bytes.isEmpty() || bytes.size > 4 * 1024 * 1024) {
                        result.error("LOG_EXPORT_SIZE", "The App Log is empty or exceeds the 4 MB export limit.", bytes.size)
                        return@setMethodCallHandler
                    }
                    val suggested = call.argument<String>("filename").orEmpty()
                    val safeName = suggested
                        .replace(Regex("[^A-Za-z0-9._-]"), "_")
                        .take(140)
                        .let { if (it.isBlank()) "spicychat-qol-android-log.txt" else it }
                        .let { if (it.lowercase().endsWith(".txt")) it else "$it.txt" }
                    val documentIntent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TITLE, safeName)
                    }
                    pendingDiagnosticExportResult = result
                    pendingDiagnosticExportBytes = bytes
                    try {
                        startActivityForResult(documentIntent, diagnosticExportRequestCode)
                    } catch (error: Exception) {
                        pendingDiagnosticExportResult = null
                        pendingDiagnosticExportBytes = null
                        result.error("LOG_EXPORT_PICKER", "Could not open the Android document picker.", error.message)
                    }
                }

                "androidMemorySnapshot" -> {
                    // App process only. Do not include Chromium renderer or
                    // system process PSS; Java/native allocator sizes overlap PSS.
                    Thread {
                        try {
                            val appMemory = android.os.Debug.MemoryInfo()
                            android.os.Debug.getMemoryInfo(appMemory)
                            val manager = getSystemService(android.content.Context.ACTIVITY_SERVICE) as android.app.ActivityManager
                            val systemMemory = android.app.ActivityManager.MemoryInfo()
                            manager.getMemoryInfo(systemMemory)
                            val runtime = Runtime.getRuntime()
                            val sample = mapOf<String, Any>(
                                "scope" to "app-process-only",
                                "rendererPssAvailable" to false,
                                "rendererPssReason" to "not-accessible-via-app-memory-sample",
                                "pid" to android.os.Process.myPid(),
                                "elapsedRealtimeMs" to android.os.SystemClock.elapsedRealtime(),
                                "appPssKiB" to appMemory.totalPss,
                                "appPrivateDirtyKiB" to appMemory.totalPrivateDirty,
                                "javaUsedBytes" to (runtime.totalMemory() - runtime.freeMemory()),
                                "javaMaxBytes" to runtime.maxMemory(),
                                "nativeAllocatorBytes" to android.os.Debug.getNativeHeapAllocatedSize(),
                                "systemAvailableBytes" to systemMemory.availMem,
                                "systemTotalBytes" to systemMemory.totalMem,
                                "systemLowMemoryThresholdBytes" to systemMemory.threshold,
                                "systemLowMemory" to systemMemory.lowMemory
                            )
                            runOnUiThread { result.success(sample) }
                        } catch (_: Exception) {
                            runOnUiThread { result.error("memory-sample-unavailable", "App memory sample unavailable", null) }
                        }
                    }.start()
                }
                "qolPrivateStorageRequest" -> {
                    val engine = qolPrivateStorage ?: QolPrivateStorage(applicationContext).also { qolPrivateStorage = it }
                    engine.request(call.argument<String>("message").orEmpty(), call.argument<String>("url").orEmpty(), call.argument<Boolean>("settings") == true, result)
                }
                "saveStagedChatExport" -> saveStagedChatExport(call, result)

                "saveVerifiedFile" -> {
                    if (interruptedExportPending() || pendingVerifiedExportResult != null || pendingVerifiedExportFile != null || verifiedExportWriteInProgress || pendingDiagnosticExportResult != null) {
                        result.success(mapOf("ok" to false, "error" to "save-busy"))
                        return@setMethodCallHandler
                    }
                    try {
                        val encoded = call.argument<String>("base64").orEmpty()
                        // Limit IPC inflation and bound verification memory.
                        if (encoded.isEmpty() || encoded.length > 34 * 1024 * 1024) {
                            result.success(mapOf("ok" to false, "error" to "invalid-size", "bytes" to 0))
                            return@setMethodCallHandler
                        }
                        // The worker decodes and checks the actual size after picking.
                        val filename = call.argument<String>("filename").orEmpty()
                            .replace(Regex("[^A-Za-z0-9._ -]"), "_")
                            .trim().take(140)
                            .ifEmpty { "spicychat-qol-export.txt" }
                        val requestedMime = call.argument<String>("mimeType").orEmpty()
                            .substringBefore(';').trim()
                        val mime = if (requestedMime.matches(Regex("^[A-Za-z0-9.+-]+/[A-Za-z0-9.+-]+$")))
                            requestedMime else "application/octet-stream"
                        val documentIntent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(Intent.EXTRA_TITLE, filename)
                        }
                        // Decode once on a worker and release the large base64
                        // string before handing the foreground to the picker.
                        verifiedExportWriteInProgress = true
                        try {
                            Thread({
                                var staged: File? = null
                                try {
                                    // Only old, app-owned staging files; no user downloads.
                                    val cutoff = System.currentTimeMillis() - 24L * 60 * 60 * 1000
                                    cacheDir.listFiles()?.filter {
                                        it.name.matches(Regex("qol-export-[A-Za-z0-9_-]+\\.pending")) &&
                                            it.lastModified() < cutoff
                                    }?.forEach { it.delete() }
                                    val file = File.createTempFile("qol-export-", ".pending", cacheDir)
                                    staged = file
                                    val bytes = Base64.decode(encoded, Base64.DEFAULT)
                                    if (bytes.isEmpty() || bytes.size > 24 * 1024 * 1024) {
                                        throw java.io.IOException("Invalid export size")
                                    }
                                    val originalDigest = MessageDigest.getInstance("SHA-256").digest(bytes)
                                    file.outputStream().use { output ->
                                        output.write(bytes)
                                        output.fd.sync()
                                    }
                                    runOnUiThread {
                                        verifiedExportWriteInProgress = false
                                        if (isFinishing || isDestroyed) {
                                            file.delete()
                                            result.success(mapOf("ok" to false, "error" to "activity-closed"))
                                        } else {
                                            pendingVerifiedExportFile = file
                                            pendingVerifiedExportDigest = originalDigest
                                            pendingVerifiedExportName = filename
                                            pendingVerifiedExportResult = result
                                            try {
                                                startActivityForResult(documentIntent, verifiedExportRequestCode)
                                            } catch (_: Exception) {
                                                pendingVerifiedExportResult = null
                                                pendingVerifiedExportFile = null
                                                pendingVerifiedExportDigest = null
                                                pendingVerifiedExportName = ""
                                                file.delete()
                                                result.success(mapOf("ok" to false, "error" to "picker-failed"))
                                            }
                                        }
                                    }
                                } catch (_: Exception) {
                                    staged?.delete()
                                    runOnUiThread {
                                        verifiedExportWriteInProgress = false
                                        result.success(mapOf("ok" to false, "error" to "stage-failed"))
                                    }
                                }
                            }, "qol-stage-export").start()
                        } catch (_: Exception) {
                            verifiedExportWriteInProgress = false
                            result.success(mapOf("ok" to false, "error" to "stage-worker-failed"))
                        }
                    } catch (error: Exception) {
                        result.success(mapOf("ok" to false, "error" to "invalid-payload"))
                    }
                }

                "installApk" -> {
                    try {
                        val path = call.argument<String>("path")?.trim().orEmpty()
                        val expectedSha = call.argument<String>("sha256")
                            ?.trim()
                            ?.lowercase()
                            ?.removePrefix("sha256:")
                            .orEmpty()

                        if (path.isEmpty()) {
                            result.error(
                                "APK_PATH_MISSING",
                                "The downloaded update APK path was missing.",
                                null,
                            )
                            return@setMethodCallHandler
                        }

                        val apk = File(path).canonicalFile
                        val cacheRoot = cacheDir.canonicalFile

                        if (
                            !apk.path.startsWith(cacheRoot.path + File.separator) ||
                            !apk.name.lowercase().endsWith(".apk") ||
                            !apk.exists() ||
                            apk.length() < 1024 * 1024
                        ) {
                            result.error(
                                "APK_INVALID",
                                "The downloaded update APK is missing or outside app cache.",
                                apk.path,
                            )
                            return@setMethodCallHandler
                        }

                        if (call.argument<Boolean>("strictChannel") == true) {
                            val expectedCode = call.argument<Number>("versionCode")?.toLong() ?: 0L
                            val expectedName = call.argument<String>("versionName").orEmpty()
                            @Suppress("DEPRECATION")
                            val flags = PackageManager.GET_SIGNATURES
                            @Suppress("DEPRECATION")
                            val candidate = packageManager.getPackageArchiveInfo(apk.path, flags)
                            @Suppress("DEPRECATION")
                            val installed = packageManager.getPackageInfo(packageName, flags)
                            @Suppress("DEPRECATION")
                            val candidateCode = if (Build.VERSION.SDK_INT >= 28)
                                candidate?.longVersionCode ?: 0L else candidate?.versionCode?.toLong() ?: 0L
                            @Suppress("DEPRECATION")
                            val installedCode = if (Build.VERSION.SDK_INT >= 28)
                                installed.longVersionCode else installed.versionCode.toLong()
                            @Suppress("DEPRECATION")
                            val candidateSigners = candidate?.signatures?.toSet().orEmpty()
                            @Suppress("DEPRECATION")
                            val installedSigners = installed.signatures?.toSet().orEmpty()
                            // Android allows same-code replacement, but only an
                            // explicitly verified opposite-channel pair is eligible.
                            val peer = call.argument<String>("equalSwitchPeer")
                            val stablePattern = Regex("""^\d+\.\d+\.\d+$""")
                            val devPattern = Regex("""^\d+\.\d+\.\d+-dev\.[1-9]\d*$""")
                            val installedName = installed.versionName.orEmpty()
                            val oppositeChannels =
                                (stablePattern.matches(installedName) && devPattern.matches(expectedName)) ||
                                (devPattern.matches(installedName) && stablePattern.matches(expectedName))
                            val equalSwitch = candidateCode == installedCode &&
                                peer == installedName && oppositeChannels
                            if (!expectedSha.matches(Regex("^[0-9a-f]{64}$")) ||
                                candidate == null || candidate.packageName != packageName ||
                                candidate.versionName != expectedName ||
                                candidateCode != expectedCode ||
                                (candidateCode <= installedCode && !equalSwitch) ||
                                candidateSigners.isEmpty() || candidateSigners != installedSigners) {
                                result.error("APK_CHANNEL_IDENTITY_INVALID",
                                    "The APK package, build code, version or signing identity is not eligible for this channel switch.", null)
                                return@setMethodCallHandler
                            }
                        }

                        if (expectedSha.matches(Regex("^[0-9a-f]{64}$"))) {
                            val actualSha = sha256(apk)
                            if (!actualSha.equals(expectedSha, ignoreCase = true)) {
                                result.error(
                                    "APK_CHECKSUM_MISMATCH",
                                    "The downloaded APK checksum did not match the release.",
                                    "expected=$expectedSha actual=$actualSha",
                                )
                                return@setMethodCallHandler
                            }
                        }

                        if (
                            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            val permissionIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            )
                            startActivity(permissionIntent)
                            result.success(
                                mapOf(
                                    "ok" to false,
                                    "permissionRequired" to true,
                                ),
                            )
                            return@setMethodCallHandler
                        }

                        val apkUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.update.fileprovider",
                            apk,
                        )

                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(
                                apkUri,
                                "application/vnd.android.package-archive",
                            )
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }

                        startActivity(installIntent)

                        result.success(
                            mapOf(
                                "ok" to true,
                                "permissionRequired" to false,
                            ),
                        )
                    } catch (error: Exception) {
                        result.error(
                            "APK_INSTALL_FAILED",
                            "Could not open the Android package installer.",
                            error.message,
                        )
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == verifiedExportRequestCode) {
            val reply = pendingVerifiedExportResult
            val staged = pendingVerifiedExportFile
            val originalDigest = pendingVerifiedExportDigest
            val name = pendingVerifiedExportName
            pendingVerifiedExportResult = null
            pendingVerifiedExportFile = null
            pendingVerifiedExportDigest = null
            pendingVerifiedExportName = ""
            if (reply == null && staged == null) return
            if (resultCode != RESULT_OK || data?.data == null) {
                if (!interruptedExportPending()) staged?.delete()
                finishStagedExport(reply, mapOf("ok" to false, "canceled" to true, "bytes" to 0))
                return
            }
            if (staged == null || originalDigest == null || originalDigest.size != 32 || !staged.isFile || staged.length() !in 1L..(256L * 1024 * 1024)) {
                if (!interruptedExportPending()) staged?.delete()
                finishStagedExport(reply, mapOf("ok" to false, "error" to "missing-data", "bytes" to 0))
                return
            }
            // DS_ANDROID_V063_EXPORT_WORKER: SAF I/O and verification run off
            // the Android UI thread; reply only after readback confirmation.
            val uri = data.data!!
            verifiedExportWriteInProgress = true
            try {
                Thread({
                    var retained: File? = null
                    val outcome: Map<String, Any> = try {
                        val source = retainExportSource(staged, originalDigest, name)
                        retained = source
                        val expectedSize = source.length().toInt()
                        val sourceDigest = MessageDigest.getInstance("SHA-256")
                        source.inputStream().use { input ->
                            val buffer = ByteArray(65536)
                            while (true) {
                                val n = input.read(buffer)
                                if (n < 0) break
                                if (n > 0) sourceDigest.update(buffer, 0, n)
                            }
                        }
                        if (!MessageDigest.isEqual(originalDigest, sourceDigest.digest())) {
                            throw java.io.IOException("Retained source verification failed")
                        }
                        val expectedDigest = MessageDigest.getInstance("SHA-256")
                        contentResolver.openOutputStream(uri, "wt")?.use { output ->
                            source.inputStream().use { input ->
                                val buffer = ByteArray(65536)
                                var sent = 0
                                while (true) {
                                    val n = input.read(buffer)
                                    if (n < 0) break
                                    if (n == 0) continue
                                    sent += n
                                    if (sent > expectedSize) throw java.io.IOException("Staged file changed")
                                    expectedDigest.update(buffer, 0, n)
                                    output.write(buffer, 0, n)
                                }
                                if (sent != expectedSize) throw java.io.IOException("Staged file changed")
                            }
                            output.flush()
                        } ?: throw java.io.IOException("Document provider refused output stream")
                        val digest = MessageDigest.getInstance("SHA-256")
                        var writtenBytes = 0
                        contentResolver.openInputStream(uri)?.use { input ->
                            val buffer = ByteArray(65536)
                            while (true) {
                                val n = input.read(buffer)
                                if (n < 0) break
                                if (n == 0) continue
                                writtenBytes += n
                                if (writtenBytes > expectedSize) break
                                digest.update(buffer, 0, n)
                            }
                        } ?: throw java.io.IOException("Document provider refused readback")
                        val verified = writtenBytes == expectedSize &&
                            MessageDigest.isEqual(originalDigest, expectedDigest.digest()) &&
                            MessageDigest.isEqual(
                                originalDigest,
                                digest.digest(),
                            )
                        if (verified) {
                            // DS_ANDROID_V066_VERIFIED_RESULT: only successful
                            // SHA-256 readback may produce a nonzero byte report.
                            mapOf("ok" to true, "success" to true, "verified" to true,
                                "bytes" to writtenBytes,
                                "bytesWritten" to writtenBytes,
                                "savedBytes" to writtenBytes,
                                "fileSize" to writtenBytes,
                                "name" to name, "filename" to name,
                                "uri" to uri.toString())
                        } else {
                            mapOf("ok" to false, "error" to "verification-mismatch",
                                "bytes" to writtenBytes, "expectedBytes" to expectedSize)
                        }
                    } catch (_: Exception) {
                        mapOf("ok" to false, "error" to "write-or-readback-failed", "bytes" to 0)
                    }
                    if (outcome["verified"] == true) clearRetainedExport(retained)
                    runOnUiThread {
                        verifiedExportWriteInProgress = false
                        finishStagedExport(reply, outcome)
                        if (outcome["verified"] != true) offerInterruptedExportRecovery()
                    }
                }, "qol-verified-file-export").start()
            } catch (_: Exception) {
                if (!interruptedExportPending()) staged.delete()
                verifiedExportWriteInProgress = false
                finishStagedExport(reply, mapOf("ok" to false, "error" to "export-worker-failed", "bytes" to 0))
            }
            return
        }
        if (requestCode != diagnosticExportRequestCode) return

        val reply = pendingDiagnosticExportResult ?: return
        val expected = pendingDiagnosticExportBytes
        pendingDiagnosticExportResult = null
        pendingDiagnosticExportBytes = null

        if (resultCode != RESULT_OK || data?.data == null) {
            reply.success(mapOf("ok" to false, "cancelled" to true))
            return
        }
        if (expected == null || expected.isEmpty()) {
            reply.error("LOG_EXPORT_EMPTY", "The App Log content was unavailable.", null)
            return
        }

        try {
            val uri = data.data!!
            val output = contentResolver.openOutputStream(uri, "wt")
                ?: throw java.io.IOException("The document provider refused the output stream.")
            output.use {
                it.write(expected)
                it.flush()
            }
            val written = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: throw java.io.IOException("The exported log cannot be read back for verification.")
            if (!expected.contentEquals(written)) {
                reply.error(
                    "LOG_EXPORT_VERIFY",
                    "The exported log did not match the original content. Use Copy App Log instead.",
                    "expected=${expected.size}, actual=${written.size}",
                )
                return
            }
            reply.success(mapOf("ok" to true, "verified" to true, "bytes" to written.size))
        } catch (error: Exception) {
            reply.error("LOG_EXPORT_FAILED", "Could not write and verify the App Log.", error.message)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != microphonePermissionRequestCode) return

        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED

        pendingMicrophonePermissionResult?.success(granted)
        pendingMicrophonePermissionResult = null
    }

    private fun hasMicrophonePermission(): Boolean =
        checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count <= 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { byte ->
            "%02x".format(byte)
        }
    }
}
