package com.kovi.kovi_talk

import android.Manifest
import android.app.Activity
import android.app.Application
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Phần chạy lâu dài của app, tách khỏi màn hình:
 * - Giữ "bộ máy" Flutter (FlutterEngine) và các phần Kotlin (âm thanh, Wi-Fi, giọng đọc) ở cấp ứng dụng,
 *   nên khi thoát ra ngoài, kể cả vuốt app khỏi danh sách đa nhiệm, phiên dịch vẫn chạy tiếp
 *   (cùng dịch vụ chạy nền SessionService).
 * - Màn hình (MainActivity) chỉ gắn vào / tách khỏi bộ máy này.
 */
class KoviApp : Application() {
    companion object {
        const val ENGINE_ID = "kovi_main"
        private const val REQUEST_PERMISSIONS = 4201
        private const val REQUEST_FILE = 4202
        private const val REQUEST_WIFI_SAVE = 4203
        private const val MAX_PICK_BYTES = 5 * 1024 * 1024

        lateinit var instance: KoviApp
            private set
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val micSink = SinkHolder(mainHandler)
    private val wifiSink = SinkHolder(mainHandler)
    private val ttsSink = SinkHolder(mainHandler)
    private val audioSink = SinkHolder(mainHandler)
    private val serviceSink = SinkHolder(mainHandler)

    lateinit var audio: AudioEngine
        private set
    lateinit var wifiLink: WifiLink
        private set
    lateinit var tts: TtsEngine
        private set
    private lateinit var errorAlert: ErrorAlert
    private val opus = OpusEncoders()

    private var activityRef: WeakReference<Activity>? = null
    private var keepScreenOn = false
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingFileResult: MethodChannel.Result? = null
    private var pendingWifiSaveResult: MethodChannel.Result? = null

    val activity: Activity? get() = activityRef?.get()

    override fun onCreate() {
        super.onCreate()
        instance = this
        CrashGuard.install(this)
        audio = AudioEngine(this, { bytes -> micSink.send(bytes) }, { state -> audioSink.send(state) })
        wifiLink = WifiLink(this) { event -> wifiSink.send(event) }
        tts = TtsEngine(this) { event -> ttsSink.send(event) }
        errorAlert = ErrorAlert(this) { audio.isRunning }

        val engine = FlutterEngine(this)
        registerChannels(engine)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        FlutterEngineCache.getInstance().put(ENGINE_ID, engine)
    }

    // ---------------------------------------------------------------- màn hình gắn / tách

    fun attachActivity(a: Activity) {
        activityRef = WeakReference(a)
        applyKeepScreenOn()
    }

    fun detachActivity(a: Activity) {
        if (activityRef?.get() === a) activityRef = null
    }

    private fun applyKeepScreenOn() {
        val w = activity?.window ?: return
        if (keepScreenOn) {
            w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    /** Bấm "Kết thúc" trên thông báo: báo cho Flutter dừng phiên. */
    fun requestStopFromNotification() {
        serviceSink.send("stop")
    }

    /** Dừng hẳn phần Kotlin (khi Flutter không tự dừng được). */
    fun forceStop() {
        for (step in listOf<() -> Unit>(
            { audio.stop() },
            { tts.stop() },
            { opus.closeAll() },
            { wifiLink.leave() },
            { wifiLink.stopWifiWatch() },
            { wifiLink.stopHotspot() },
            { wifiLink.stopInternetWatch() },
        )) {
            try { step() } catch (e: Exception) { android.util.Log.w("KoviApp", "forceStop", e) }
        }
        keepScreenOn = false
        applyKeepScreenOn()
    }

    // ---------------------------------------------------------------- kênh Flutter ↔ Kotlin

    private fun registerChannels(engine: FlutterEngine) {
        val messenger = engine.dartExecutor.binaryMessenger
        EventChannel(messenger, "kovi/mic").setStreamHandler(micSink)
        EventChannel(messenger, "kovi/wifi_events").setStreamHandler(wifiSink)
        EventChannel(messenger, "kovi/tts_events").setStreamHandler(ttsSink)
        EventChannel(messenger, "kovi/audio_events").setStreamHandler(audioSink)
        EventChannel(messenger, "kovi/service_events").setStreamHandler(serviceSink)
        MethodChannel(messenger, "kovi/native").setMethodCallHandler { call, result -> handle(call, SafeResult(result, call.method)) }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "requestPermissions" -> askPermissions(result, micOnly = false)
                "requestMicPermission" -> askPermissions(result, micOnly = true)
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "logDir" -> {
                    val base = getExternalFilesDir(null) ?: filesDir
                    val dir = java.io.File(base, "logs").apply { mkdirs() }
                    result.success(dir.absolutePath)
                }
                "appDir" -> result.success(filesDir.absolutePath)
                "keepScreenOn" -> {
                    keepScreenOn = call.arguments as? Boolean != false
                    applyKeepScreenOn()
                    result.success(null)
                }
                "moveToBack" -> {
                    activity?.moveTaskToBack(true)
                    result.success(null)
                }
                "audioStart" -> result.success(
                    audio.start(
                        call.argument<String>("source") ?: "communication",
                        call.argument<Boolean>("speaker") == true,
                    )
                )
                "audioStop" -> {
                    audio.stop()
                    result.success(null)
                }
                "audioPlay" -> {
                    (call.arguments as? ByteArray)?.let { audio.play(it) }
                    result.success(null)
                }
                "opusOpen" -> opus.open(call.argument<Int>("id") ?: 0, call.argument<Int>("bitrate") ?: 32000) { result.success(it) }
                "opusEncode" -> opus.encode(call.argument<Int>("id") ?: 0, call.argument<ByteArray>("pcm") ?: ByteArray(0)) {
                    result.success(it)
                }
                "opusFlush" -> opus.flush(call.argument<Int>("id") ?: 0) { result.success(it) }
                "opusClose" -> {
                    opus.close(call.argument<Int>("id") ?: 0)
                    result.success(null)
                }
                "audioRoute" -> result.success(audio.route())
                "audioSelect" -> {
                    audio.selectPreferred((call.arguments as? Number)?.toInt())
                    result.success(audio.route())
                }
                "audioReselect" -> {
                    audio.reselect()
                    result.success(audio.route())
                }
                "hotspotStart" -> wifiLink.startHotspot(result)
                "hotspotStop" -> {
                    wifiLink.stopHotspot()
                    wifiLink.stopInternetWatch()
                    result.success(null)
                }
                "wifiJoin" -> {
                    wifiLink.join(
                        call.argument<String>("ssid")!!,
                        call.argument<String>("passphrase"),
                        call.argument<String>("security") ?: "wpa2",
                    )
                    result.success(null)
                }
                "wifiCheck" -> result.success(mapOf("other_wifi_with_internet" to wifiLink.otherWifiWithInternet()))
                "openWifiSettings" -> {
                    val intent = Intent(android.provider.Settings.ACTION_WIFI_SETTINGS)
                    val a = activity
                    if (a != null) a.startActivity(intent) else startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                "wifiLeave" -> {
                    wifiLink.leave()
                    wifiLink.stopWifiWatch()
                    result.success(null)
                }
                "tetherIp" -> result.success(wifiLink.tetherIp())
                "wifiWatch" -> {
                    wifiLink.watchWifi(call.arguments as? String)
                    result.success(null)
                }
                "wifiJoinHost" -> result.success(
                    wifiLink.joinHost(
                        call.argument<String>("ssid") ?: "",
                        call.argument<String>("passphrase"),
                        call.argument<String>("security") ?: "wpa2",
                    ),
                )
                "wifiCancelJoinHost" -> {
                    wifiLink.cancelJoinHost()
                    result.success(null)
                }
                "wifiSearch" -> {
                    wifiLink.setSearching(call.arguments as? Boolean == true)
                    result.success(null)
                }
                "wifiSave" -> saveWifi(
                    call.argument<String>("ssid") ?: "",
                    call.argument<String>("passphrase"),
                    call.argument<String>("security") ?: "wpa2",
                    result,
                )
                "openTetherSettings" -> {
                    openTetherSettings()
                    result.success(null)
                }
                "reportBadNetwork" -> result.success(wifiLink.reportBadNetwork())
                "alertError" -> result.success(errorAlert.alert(call.argument<Boolean>("tone") != false))
                "internetWatch" -> {
                    wifiLink.watchInternet()
                    result.success(null)
                }
                "ttsPrepare" -> tts.prepare(call.arguments as? String ?: "vi") { status -> result.success(status) }
                "ttsSpeak" -> {
                    val allowSpeaker = call.argument<Boolean>("allowSpeaker") == true
                    tts.speak(
                        call.argument<String>("text") ?: "",
                        call.argument<String>("id") ?: "",
                        (call.argument<Double>("rate") ?: 1.0).toFloat(),
                    ) { audio.canPlayTranslation(allowSpeaker) }
                    result.success(null)
                }
                "ttsStop" -> {
                    tts.stop()
                    result.success(null)
                }
                "ttsVoices" -> result.success(tts.voices(call.arguments as? String ?: "vi"))
                "ttsSetVoice" -> result.success(tts.setVoice(call.arguments as? String ?: ""))
                "ttsPreview" -> {
                    tts.preview(
                        call.argument<String>("text") ?: "",
                        (call.argument<Double>("rate") ?: 1.0).toFloat(),
                    )
                    result.success(null)
                }
                "serviceStart" -> {
                    // false: ví dụ ForegroundServiceStartNotAllowedException khi app đang ở nền (Android 12+)
                    val text = call.argument<String>("text") ?: "Đang dịch hội thoại"
                    result.success(SessionService.start(this, text, call.argument<Boolean>("wifi_scan") == true, call.argument<String>("stop")))
                }
                "serviceMode" -> result.success(SessionService.mode)
                "deviceHealth" -> result.success(deviceHealth())
                "wifiInfo" -> result.success(wifiInfo())
                // ---- nhật ký gửi hỗ trợ
                "deviceInfo" -> result.success(deviceInfo())
                "ownLogcat" -> {
                    val lines = (call.arguments as? Number)?.toInt() ?: 2000
                    Thread {
                        val log = CrashGuard.ownLogcat(lines)
                        mainHandler.post { result.success(log) } // trả kết quả trên luồng chính
                    }.start()
                }
                "shareDir" -> result.success(LogShareProvider.dir(this).absolutePath)
                "shareFile" -> {
                    val args = call.arguments as? Map<*, *>
                    result.success(shareFile(args?.get("path") as? String, args?.get("title") as? String ?: "KoVi Talk"))
                }
                "zipFiles" -> {
                    val args = call.arguments as? Map<*, *>
                    val paths = (args?.get("paths") as? List<*>)?.filterIsInstance<String>() ?: emptyList()
                    val name = args?.get("name") as? String ?: "kovi_doan_noi.zip"
                    Thread {
                        val zip = try { zipFiles(paths, name) } catch (e: Exception) {
                            android.util.Log.w("KoviApp", "zipFiles", e); null
                        }
                        mainHandler.post { result.success(zip) }
                    }.start()
                }
                "saveToDownloads" -> {
                    val path = (call.arguments as? Map<*, *>)?.get("path") as? String
                    Thread {
                        val saved = try { saveToDownloads(path) } catch (e: Exception) {
                            android.util.Log.w("KoviApp", "saveToDownloads", e); null
                        }
                        mainHandler.post { result.success(saved) }
                    }.start()
                }
                "abnormalExit" -> result.success(CrashGuard.unseenAbnormal(this))
                "ackAbnormalExit" -> {
                    CrashGuard.ackAbnormal(this)
                    result.success(null)
                }
                "batteryExempt" -> {
                    val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }
                "requestBatteryExempt" -> {
                    val a = activity
                    val ask = Intent(
                        android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                        android.net.Uri.parse("package:$packageName"),
                    )
                    try {
                        if (a != null) a.startActivity(ask) else startActivity(ask.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (e: Exception) {
                        val list = Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                        if (a != null) a.startActivity(list) else startActivity(list.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    result.success(null)
                }
                "serviceStop" -> {
                    SessionService.stop(this)
                    result.success(null)
                }
                "pickFile" -> pickFile(result)
                else -> result.notImplemented()
            }
        } catch (e: VirtualMachineError) {
            throw e
        } catch (e: Throwable) {
            // Kể cả lỗi kiểu NoSuchMethodError (hàm Android không có trên bản Android cũ): báo lỗi, không tắt app
            result.error("native_error", e.message ?: e.toString(), null)
        }
    }

    // ---------------------------------------------------------------- quyền

    private fun granted(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    private fun missingPermissions(): List<String> {
        val wanted = mutableListOf(Manifest.permission.RECORD_AUDIO)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) wanted += Manifest.permission.BLUETOOTH_CONNECT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) wanted += Manifest.permission.NEARBY_WIFI_DEVICES
        // Bật điểm phát Wi-Fi cần quyền Vị trí trên Android 12 trở xuống; xin luôn ở mọi bản cho chắc.
        wanted += Manifest.permission.ACCESS_FINE_LOCATION
        wanted += Manifest.permission.ACCESS_COARSE_LOCATION
        return wanted.filter { !granted(it) }
    }

    /** Quyền không bắt buộc: thông báo (để thấy và bấm được "Kết thúc" khi chạy nền). */
    private fun missingOptionalPermissions(): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return emptyList()
        val p = Manifest.permission.POST_NOTIFICATIONS
        return if (granted(p)) emptyList() else listOf(p)
    }

    /** Lần xin quyền đang chờ chỉ cần micro (chế độ một máy: không nối máy khác nên không cần Vị trí, Bluetooth…). */
    private var pendingMicOnly = false

    private fun permissionsOk(micOnly: Boolean) =
        if (micOnly) granted(Manifest.permission.RECORD_AUDIO) else missingPermissions().isEmpty()

    private fun askPermissions(result: MethodChannel.Result, micOnly: Boolean) {
        val missing = if (micOnly) {
            listOf(Manifest.permission.RECORD_AUDIO).filter { !granted(it) }
        } else {
            missingPermissions() + missingOptionalPermissions()
        }
        if (missing.isEmpty()) {
            result.success(true)
            return
        }
        val a = activity
        if (a == null) {
            result.success(permissionsOk(micOnly))
            return
        }
        pendingPermissionResult?.success(false)
        pendingPermissionResult = result
        pendingMicOnly = micOnly
        a.requestPermissions(missing.toTypedArray(), REQUEST_PERMISSIONS)
    }

    fun onPermissionsResult(requestCode: Int) {
        if (requestCode != REQUEST_PERMISSIONS) return
        val pending = pendingPermissionResult ?: return
        pendingPermissionResult = null
        pending.success(permissionsOk(pendingMicOnly))
    }

    // ---------------------------------------------------------------- Điểm phát di động

    /** Mở trang cài đặt Điểm phát di động (Samsung / Android gốc), không được thì trang Kết nối chung. */
    private fun openTetherSettings() {
        val candidates = listOf(
            Intent("android.settings.TETHER_SETTINGS"),
            Intent().setClassName("com.android.settings", "com.android.settings.TetherSettings"),
            Intent().setClassName("com.android.settings", "com.android.settings.Settings\$TetherSettingsActivity"),
            Intent(android.provider.Settings.ACTION_WIRELESS_SETTINGS),
        )
        val a = activity
        for (intent in candidates) {
            try {
                if (a != null) a.startActivity(intent) else startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            } catch (e: Exception) {
                // thử trang tiếp theo
            }
        }
    }

    /** Lưu mạng Wi-Fi của máy chủ vào máy khách. Trả về "saved" | "rejected" | "unsupported" | "no_screen". */
    private fun saveWifi(ssid: String, passphrase: String?, security: String, result: MethodChannel.Result) {
        val intent = try {
            wifiLink.saveNetworkIntent(ssid, passphrase, security)
        } catch (e: Exception) {
            result.error("wifi_save", "Tên mạng / mật khẩu không hợp lệ: ${e.message}", null)
            return
        }
        if (intent == null) {
            result.success("unsupported")
            return
        }
        val a = activity
        if (a == null) {
            result.success("no_screen")
            return
        }
        pendingWifiSaveResult?.success("rejected")
        pendingWifiSaveResult = result
        try {
            a.startActivityForResult(intent, REQUEST_WIFI_SAVE)
        } catch (e: Exception) {
            pendingWifiSaveResult = null
            result.success("unsupported")
        }
    }

    private fun onWifiSaveResult(resultCode: Int, data: Intent?) {
        val pending = pendingWifiSaveResult ?: return
        pendingWifiSaveResult = null
        if (resultCode != Activity.RESULT_OK) {
            pending.success("rejected")
            return
        }
        val codes = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            data?.getIntegerArrayListExtra(android.provider.Settings.EXTRA_WIFI_NETWORK_RESULT_LIST)
        } else {
            null
        }
        val ok = codes == null || codes.all {
            it == android.provider.Settings.ADD_WIFI_RESULT_SUCCESS || it == android.provider.Settings.ADD_WIFI_RESULT_ALREADY_EXISTS
        }
        pending.success(if (ok) "saved" else "rejected")
    }

    // ---------------------------------------------------------------- chọn file (từ khóa)

    private fun deviceInfo(): Map<String, Any?> {
        val info = HashMap<String, Any?>()
        info["manufacturer"] = Build.MANUFACTURER
        info["model"] = Build.MODEL
        info["device"] = Build.DEVICE
        info["android"] = Build.VERSION.RELEASE
        info["sdk"] = Build.VERSION.SDK_INT
        info["security_patch"] = if (Build.VERSION.SDK_INT >= 23) Build.VERSION.SECURITY_PATCH else null
        try {
            val pi = packageManager.getPackageInfo(packageName, 0)
            info["app_version"] = pi.versionName
            info["app_build"] = if (Build.VERSION.SDK_INT >= 28) pi.longVersionCode else @Suppress("DEPRECATION") pi.versionCode.toLong()
            info["installed"] = pi.lastUpdateTime
        } catch (e: Exception) {
        }
        try {
            val am = getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
            val mi = android.app.ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
            info["ram_total_mb"] = mi.totalMem / 1048576
            info["ram_free_mb"] = mi.availMem / 1048576
            info["low_ram"] = mi.lowMemory
        } catch (e: Exception) {
        }
        try {
            val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
            info["battery_exempt"] = pm.isIgnoringBatteryOptimizations(packageName)
            info["power_save"] = pm.isPowerSaveMode
        } catch (e: Exception) {
        }
        return info
    }

    /** Mở bảng "Chia sẻ" của Android cho file trong thư mục share (Zalo, Gmail, KakaoTalk, Quick Share…). */
    private fun shareFile(path: String?, title: String): Boolean {
        if (path == null) return false
        val dir = LogShareProvider.dir(this)
        var f = java.io.File(path)
        if (!f.isFile) return false
        if (f.parentFile?.canonicalPath != dir.canonicalPath) {
            val copy = java.io.File(dir, f.name)
            f.copyTo(copy, overwrite = true)
            f = copy
        }
        val uri = LogShareProvider.uriFor(this, f)
        val send = Intent(Intent.ACTION_SEND).apply {
            type = LogShareProvider.mimeOf(f.name)
            putExtra(Intent.EXTRA_STREAM, uri)
            // Chỉ gửi file, không kèm chữ / tiêu đề: có app (Chrome…) lấy chữ đó đem đi tìm kiếm thay vì nhận file.
            // Tên file đã đủ rõ (kovi_nhat_ky_<máy>_<giờ>.txt).
            clipData = android.content.ClipData.newRawUri(f.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(send, title).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val a = activity
        if (a != null) a.startActivity(chooser) else startActivity(chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        return true
    }

    /** Gộp các đoạn ghi âm đã lưu thành một file .zip trong thư mục chia sẻ. null = không có file nào. */
    private fun zipFiles(paths: List<String>, name: String): String? {
        val files = paths.map { java.io.File(it) }.filter { it.isFile }
        if (files.isEmpty()) return null
        val dir = LogShareProvider.dir(this)
        dir.listFiles()?.filter { it.name.endsWith(".zip") }?.forEach { it.delete() } // bản gộp của lần gửi trước
        val out = java.io.File(dir, name)
        java.util.zip.ZipOutputStream(out.outputStream().buffered()).use { zip ->
            for (f in files) {
                zip.putNextEntry(java.util.zip.ZipEntry(f.name))
                f.inputStream().use { it.copyTo(zip) }
                zip.closeEntry()
            }
        }
        return out.absolutePath
    }

    /** Chép file vào Tải về/KoVi Talk (Android 10+, không cần quyền). Trả về chỗ đã lưu, null nếu không được. */
    private fun saveToDownloads(path: String?): String? {
        if (path == null || Build.VERSION.SDK_INT < 29) return null
        val src = java.io.File(path)
        if (!src.isFile) return null
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, src.name)
            put(android.provider.MediaStore.MediaColumns.MIME_TYPE, LogShareProvider.mimeOf(src.name))
            put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, android.os.Environment.DIRECTORY_DOWNLOADS + "/KoVi Talk")
            put(android.provider.MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: return null
        try {
            contentResolver.openOutputStream(uri)?.use { out -> src.inputStream().use { it.copyTo(out) } } ?: return null
            values.clear()
            values.put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
        } catch (e: Exception) {
            try { contentResolver.delete(uri, null, null) } catch (ignored: Exception) {}
            throw e
        }
        return "Tải về/KoVi Talk/${src.name}"
    }

    /**
     * Pin và nhiệt độ: {level: %, charging, temp_c (nhiệt độ pin), thermal (0 = bình thường … 6; -1 = không rõ)}.
     * Đọc từ tin "pin thay đổi" Android giữ sẵn – không cần quyền, không tốn pin.
     */
    private fun deviceHealth(): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        try {
            val b = registerReceiver(null, android.content.IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            if (b != null) {
                val level = b.getIntExtra(android.os.BatteryManager.EXTRA_LEVEL, -1)
                val scale = b.getIntExtra(android.os.BatteryManager.EXTRA_SCALE, 100)
                if (level >= 0 && scale > 0) out["level"] = level * 100 / scale
                val plugged = b.getIntExtra(android.os.BatteryManager.EXTRA_PLUGGED, 0)
                val status = b.getIntExtra(android.os.BatteryManager.EXTRA_STATUS, -1)
                out["charging"] = plugged != 0 || status == android.os.BatteryManager.BATTERY_STATUS_CHARGING ||
                    status == android.os.BatteryManager.BATTERY_STATUS_FULL
                val temp = b.getIntExtra(android.os.BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
                if (temp != Int.MIN_VALUE) out["temp_c"] = temp / 10.0
                val volt = b.getIntExtra(android.os.BatteryManager.EXTRA_VOLTAGE, -1)
                if (volt > 0) out["volt_mv"] = volt
            }
            // Dòng điện để ghi nhật ký (5.40, lib/diagnostics/power_meter.dart). Đơn vị và dấu tùy hãng.
            val bm = getSystemService(BATTERY_SERVICE) as android.os.BatteryManager
            out["current"] = bm.getIntProperty(android.os.BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
            out["screen_on"] = (getSystemService(POWER_SERVICE) as android.os.PowerManager).isInteractive
        } catch (e: Exception) {
            android.util.Log.w("KoviApp", "battery", e)
        }
        out["thermal"] = try {
            if (Build.VERSION.SDK_INT >= 29) {
                (getSystemService(POWER_SERVICE) as android.os.PowerManager).currentThermalStatus
            } else -1
        } catch (e: Exception) {
            -1
        }
        return out
    }

    /**
     * Tình trạng Wi-Fi + màn hình lúc mất kết nối hai máy (ghi vào nhật ký để tìm nguyên nhân):
     * {sta_enabled, rssi (dBm), freq (MHz), link_mbps, screen_on, doze}. Không cần quyền vị trí (không đọc tên mạng).
     */
    @Suppress("DEPRECATION")
    private fun wifiInfo(): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        try {
            val wm = applicationContext.getSystemService(WIFI_SERVICE) as android.net.wifi.WifiManager
            out["sta_enabled"] = wm.isWifiEnabled
            val info = wm.connectionInfo
            if (info != null && info.frequency > 0) {
                out["rssi"] = info.rssi
                out["freq"] = info.frequency
                out["link_mbps"] = info.linkSpeed
            }
        } catch (e: Exception) {
            android.util.Log.w("KoviApp", "wifiInfo", e)
        }
        try {
            val pm = getSystemService(POWER_SERVICE) as android.os.PowerManager
            out["screen_on"] = pm.isInteractive
            out["doze"] = pm.isDeviceIdleMode
        } catch (e: Exception) {
            android.util.Log.w("KoviApp", "power", e)
        }
        return out
    }

    private fun pickFile(result: MethodChannel.Result) {
        val a = activity
        if (a == null) {
            result.success(null)
            return
        }
        pendingFileResult?.success(null)
        pendingFileResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
        try {
            a.startActivityForResult(intent, REQUEST_FILE)
        } catch (e: Exception) {
            pendingFileResult = null
            result.error("picker", "Không mở được trình chọn file: ${e.message}", null)
        }
    }

    fun onFileResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_WIFI_SAVE) {
            onWifiSaveResult(resultCode, data)
            return
        }
        if (requestCode != REQUEST_FILE) return
        val pending = pendingFileResult ?: return
        pendingFileResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending.success(null)
            return
        }
        // Đọc ở luồng nền, dừng ngay khi quá 5 MB (DE_XUAT_SUA_LOI_V523 mục 1.5): chọn nhầm video / file trên Drive
        // không còn làm treo (ANR) hay hết bộ nhớ. Trả kết quả về luồng chính.
        Thread {
            var bytes: ByteArray? = null
            var err: String? = null
            try {
                bytes = contentResolver.openInputStream(uri)?.use { readAtMost(it, MAX_PICK_BYTES) }
                if (bytes == null || bytes.isEmpty()) err = "File rỗng"
                else if (bytes.size > MAX_PICK_BYTES) err = "File lớn hơn 5 MB"
            } catch (e: Throwable) {
                err = "Không đọc được file: ${if (e is OutOfMemoryError) "không đủ bộ nhớ" else e.message}"
            }
            val ok = bytes
            mainHandler.post {
                if (err != null || ok == null) {
                    pending.error("file", err ?: "File rỗng", null)
                } else {
                    pending.success(mapOf("name" to (uri.lastPathSegment ?: "glossary.csv"), "bytes" to ok))
                }
            }
        }.start()
    }

    /** Đọc tối đa [max] + 1 byte: dài hơn [max] nghĩa là file quá lớn, khỏi đọc tiếp. */
    private fun readAtMost(input: java.io.InputStream, max: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(64 * 1024)
        while (out.size() <= max) {
            val n = input.read(buf)
            if (n < 0) break
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }
}

/** Giữ EventSink của một kênh sự kiện; gửi dữ liệu về Flutter luôn trên luồng chính. */
class SinkHolder(private val handler: Handler) : EventChannel.StreamHandler {
    @Volatile private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun send(value: Any?) {
        handler.post { sink?.success(value) }
    }
}
