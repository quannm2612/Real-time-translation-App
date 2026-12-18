package com.kovi.kovi_talk

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log

/**
 * Dịch vụ chạy nền trong suốt phiên dịch: cho phép dùng micro khi khóa màn hình,
 * giữ CPU (wake lock) và giữ Wi-Fi ở chế độ độ trễ thấp (Wi-Fi lock) để đường truyền giữa hai máy không bị chậm.
 */
class SessionService : Service() {
    companion object {
        private const val TAG = "KoviService"
        private const val CHANNEL_ID = "kovi_session"
        private const val NOTIFICATION_ID = 7101
        const val EXTRA_TEXT = "text"
        private const val EXTRA_WIFI_SCAN = "wifi_scan"
        private const val EXTRA_STOP = "stop"
        const val ACTION_STOP = "com.kovi.kovi_talk.STOP"

        /** Kiểu chạy nền đang dùng ("microphone" | "connected_device" | "plain"), null = chưa chạy. */
        @Volatile
        var mode: String? = null
            private set

        /** Đã gọi startForegroundService nhưng dịch vụ chưa kịp vào chế độ chạy nền. */
        @Volatile
        private var starting = false

        /** Có lệnh tắt đến trong lúc [starting] → dịch vụ tự tắt ngay sau khi vào chế độ chạy nền. */
        @Volatile
        private var pendingStop = false

        @Volatile
        private var startingSinceMs = 0L

        /**
         * Bật dịch vụ. Trả về false nếu Android không cho (ví dụ app đang ở nền trên Android 12+).
         * [wifiScan]: máy khách cần dò lại điểm phát cả khi tắt màn hình (xem [startForegroundSafely]).
         */
        fun start(context: Context, text: String, wifiScan: Boolean = false, stopLabel: String? = null): Boolean {
            pendingStop = false
            starting = true
            startingSinceMs = System.currentTimeMillis()
            return try {
                context.startForegroundService(
                    Intent(context, SessionService::class.java).putExtra(EXTRA_TEXT, text).putExtra(EXTRA_WIFI_SCAN, wifiScan)
                        .putExtra(EXTRA_STOP, stopLabel)
                )
                true
            } catch (e: Exception) {
                starting = false
                Log.w(TAG, "startForegroundService", e)
                false
            }
        }

        /**
         * Tắt dịch vụ. KHÔNG được gọi stopService khi dịch vụ chưa kịp gọi startForeground: Android 12+ đóng app
         * ngay (ForegroundServiceDidNotStartInTimeException) – lỗi này đã gặp khi bấm Bắt đầu rồi Kết thúc
         * thật nhanh. Khi đó chỉ ghi nhớ, dịch vụ tự tắt ngay sau khi vào chế độ chạy nền.
         */
        fun stop(context: Context) {
            // (Quá 15 giây mà dịch vụ vẫn chưa chạy thì coi như không chạy nữa – tắt luôn)
            if (starting && System.currentTimeMillis() - startingSinceMs < 15000) {
                pendingStop = true
                return
            }
            starting = false
            context.stopService(Intent(context, SessionService::class.java))
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private val forceStopPending = Runnable {
        KoviApp.instance.forceStop()
        stopSelf()
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    /** Khóa Wi-Fi cho lúc tắt màn hình / app chạy nền (khóa "độ trễ thấp" chỉ có tác dụng khi app đang hiện
     *  và màn hình sáng). */
    private var wifiLockScreenOff: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // A new start supersedes the previous notification's delayed cleanup.
        handler.removeCallbacks(forceStopPending)
        if (intent?.action == ACTION_STOP) {
            // Bấm "Kết thúc" trên thông báo: nhờ Flutter dừng phiên gọn gàng; quá 3 giây thì tự dừng hẳn
            KoviApp.instance.requestStopFromNotification()
            handler.postDelayed(forceStopPending, 3000)
            return START_NOT_STICKY
        }
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: "Đang dịch hội thoại"
        val notification = try {
            buildNotification(text, intent?.getStringExtra(EXTRA_STOP) ?: "Kết thúc")
        } catch (e: Exception) {
            Log.w(TAG, "buildNotification", e)
            Notification.Builder(this, CHANNEL_ID).setSmallIcon(android.R.drawable.ic_btn_speak_now).build()
        }
        mode = startForegroundSafely(notification, intent?.getBooleanExtra(EXTRA_WIFI_SCAN, false) == true)
        starting = false
        if (pendingStop) {
            // Lệnh tắt đã đến trong lúc đang bật: giờ đã vào chế độ chạy nền nên tắt được an toàn
            pendingStop = false
            stopSelf()
            return START_NOT_STICKY
        }
        if (mode == null) {
            // Đã gọi startForegroundService mà không vào được chế độ chạy nền: Android sẽ đóng app nếu dừng
            // dịch vụ ngay. Hiếm gặp (đã thử 3 cách) – ghi lại và dừng.
            Log.w(TAG, "Không chạy được dịch vụ nền theo cách nào")
            stopSelf()
            return START_NOT_STICKY
        }
        acquireLocks()
        return START_NOT_STICKY
    }

    /**
     * Thử lần lượt: micro + thiết bị kết nối → chỉ thiết bị kết nối → không loại.
     * Android 14+ chỉ cho chạy nền kiểu "micro" khi app đang hiện trên màn hình và đã có quyền ghi âm; nếu không
     * được thì vẫn giữ dịch vụ (điểm phát Wi-Fi, kết nối hai máy, wake lock) thay vì để app bị đóng.
     * Trả về "microphone" | "connected_device" | "plain" | null (thất bại).
     *
     * [wifiScan]: thêm kiểu "vị trí". Thiếu nó thì lúc tắt màn hình Android từ chối mọi lệnh dò Wi-Fi của app (đo trên
     * Android 17: startScan() trả false, danh sách rỗng) → máy khách rớt điểm phát không được dò lại sớm. Không được
     * cấp (thiếu quyền Vị trí) thì chạy như cũ.
     */
    private fun startForegroundSafely(notification: Notification, wifiScan: Boolean): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            return try {
                startForeground(NOTIFICATION_ID, notification)
                "plain"
            } catch (e: Exception) {
                Log.w(TAG, "startForeground", e)
                null
            }
        }
        val micAndLink = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        val attempts = listOfNotNull(
            if (wifiScan) "microphone" to (micAndLink or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION) else null,
            "microphone" to micAndLink,
            "connected_device" to ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
        )
        for ((name, type) in attempts) {
            try {
                startForeground(NOTIFICATION_ID, notification, type)
                return name
            } catch (e: Exception) {
                Log.w(TAG, "startForeground($name) thất bại", e)
            }
        }
        // Android 10–13: còn cách chạy nền không khai báo kiểu (Android 14+ bắt buộc có kiểu)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            try {
                startForeground(NOTIFICATION_ID, notification)
                return "plain"
            } catch (e: Exception) {
                Log.w(TAG, "startForeground(plain) thất bại", e)
            }
        }
        return null
    }

    private fun buildNotification(text: String, stopLabel: String): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Phiên dịch đang chạy · 통역 중", NotificationManager.IMPORTANCE_LOW)
            )
        }
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stop = PendingIntent.getService(
            this,
            1,
            Intent(this, SessionService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stopAction = Notification.Action.Builder(
            android.graphics.drawable.Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
            stopLabel,
            stop,
        ).build()
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("KoVi Talk")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(stopAction)
            .build()
    }

    @SuppressLint("WakelockTimeout")
    @Suppress("DEPRECATION")
    private fun acquireLocks() {
        // Giữ CPU suốt phiên, KHÔNG giới hạn thời gian: bản cũ acquire(6 giờ) rồi không gia hạn → phiên dài hơn 6 giờ
        // (máy thật 29/11: 7,5 giờ) mất khóa, lúc tạm dừng (không thu âm) CPU có thể ngủ. onDestroy() luôn nhả khóa.
        // (DE_XUAT_SUA_LOI_V523 mục 1.2)
        if (wakeLock == null) {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "kovi:session").apply {
                setReferenceCounted(false)
            }
        }
        wakeLock?.let { if (!it.isHeld) it.acquire() }
        val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        // Bản cũ (Android 10+) chỉ giữ khóa "độ trễ thấp". Android chỉ bật khóa này khi app ĐANG HIỆN và màn hình
        // SÁNG; tắt màn hình là không còn khóa nào → Wi-Fi máy khách vào chế độ tiết kiệm pin, gói tin bị giữ lại /
        // đến dồn → "không nhận được dữ liệu 5 giây" → ngắt và nối lại. Android hướng dẫn giữ CẢ HAI: độ trễ thấp
        // khi màn hình sáng, hiệu năng cao (HIGH_PERF) cho lúc còn lại.
        if (wifiLock == null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            wifiLock = createLock(wm, WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "kovi:link")
        }
        if (wifiLockScreenOff == null) {
            wifiLockScreenOff = createLock(wm, WifiManager.WIFI_MODE_FULL_HIGH_PERF, "kovi:link_screen_off")
        }
    }

    @Suppress("DEPRECATION")
    private fun createLock(wm: WifiManager, mode: Int, tag: String): WifiManager.WifiLock? = try {
        wm.createWifiLock(mode, tag).apply {
            setReferenceCounted(false)
            acquire()
        }
    } catch (e: Exception) {
        Log.w(TAG, "wifi lock $tag", e)
        null
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
            wifiLock?.let { if (it.isHeld) it.release() }
            wifiLockScreenOff?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            Log.w(TAG, "release locks", e)
        }
        wakeLock = null
        wifiLock = null
        wifiLockScreenOff = null
        mode = null
        super.onDestroy()
    }
}
