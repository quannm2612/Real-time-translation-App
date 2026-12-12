package com.kovi.kovi_talk

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Ghi lại crash để tìm nguyên nhân khi app tự tắt trên máy thật:
 * - Lỗi Kotlin/Java không bắt được → file Android/data/com.kovi.kovi_talk/files/logs/crash_<giờ>.txt
 *   (rồi vẫn để Android đóng app như bình thường).
 * - Lần mở sau: lý do Android đã đóng app các lần trước (crash, ANR – treo, thiếu RAM, hệ thống dọn…),
 *   lấy từ ActivityManager (Android 11+), ghi vào logs/ly_do_app_tat.txt.
 */
object CrashGuard {
    private const val TAG = "KoviCrash"

    fun install(app: Application) {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                val sw = StringWriter()
                error.printStackTrace(PrintWriter(sw))
                val text = "Thời điểm: ${stamp()}\nLuồng: ${thread.name}\nAndroid ${Build.VERSION.RELEASE} " +
                    "(API ${Build.VERSION.SDK_INT}), ${Build.MANUFACTURER} ${Build.MODEL}\n\n$sw"
                File(logDir(app), "crash_${fileStamp()}.txt").writeText(text + "\n----- logcat của app -----\n" + ownLogcat(400))
                markUnseen(app, "${stamp()}  CRASH (lỗi Kotlin/Java): ${error.javaClass.simpleName}: ${error.message ?: ""}")
            } catch (ignored: Throwable) {
            }
            previous?.uncaughtException(thread, error)
        }
        try {
            recordExitReasons(app)
        } catch (e: Throwable) {
            Log.w(TAG, "exit reasons", e)
        }
    }

    private const val PREFS = "kovi_crash"
    private const val UNSEEN = "unseen_abnormal"

    /**
     * Logcat của chính app (lần chạy này), [lines] dòng cuối. Không cần quyền: Android cho app đọc log của nó.
     * Chạy lệnh ngoài → gọi ở luồng nền.
     */
    fun ownLogcat(lines: Int): String = try {
        val p = ProcessBuilder(
            "logcat", "-d", "-v", "time", "-t", lines.coerceIn(10, 20000).toString(),
            "--pid=${android.os.Process.myPid()}",
        ).redirectErrorStream(true).start()
        // StringBuffer: luồng đọc có thể còn ghi khi join() hết giờ (DE_XUAT_SUA_LOI_V523 mục 2.6)
        val out = StringBuffer()
        val reader = Thread {
            try {
                p.inputStream.bufferedReader().forEachLine {
                    synchronized(out) { if (out.length < 3_000_000) out.append(it).append('\n') }
                }
            } catch (ignored: Throwable) {
            }
        }.apply { start() }
        if (!p.waitFor(4, java.util.concurrent.TimeUnit.SECONDS)) p.destroyForcibly()
        reader.join(2000)
        synchronized(out) { out.toString() }
    } catch (e: Throwable) {
        "Không đọc được logcat: $e\n"
    }

    /** Ghi nhớ lần tắt bất thường chưa báo cho người dùng (màn hình đầu hiện thẻ "Gửi nhật ký"). */
    private fun markUnseen(ctx: Context, line: String) {
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val old = prefs.getString(UNSEEN, null)
        val lines = ((old?.split("\n") ?: emptyList()) + line).filter { it.isNotBlank() }.takeLast(5)
        prefs.edit().putString(UNSEEN, lines.joinToString("\n")).commit()
    }

    /** Các lần app bị tắt bất thường chưa báo (null = không có). */
    fun unseenAbnormal(ctx: Context): String? =
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(UNSEEN, null)?.takeIf { it.isNotBlank() }

    fun ackAbnormal(ctx: Context) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(UNSEEN).apply()
    }

    private fun logDir(ctx: Context): File =
        File(ctx.getExternalFilesDir(null) ?: ctx.filesDir, "logs").apply { mkdirs() }

    private fun stamp() = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date())
    private fun fileStamp() = SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", Locale.US).format(Date())

    /** Ghi các lần app bị đóng bất thường (chưa ghi lần nào) vào logs/ly_do_app_tat.txt. */
    private fun recordExitReasons(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val prefs = ctx.getSharedPreferences("kovi_crash", Context.MODE_PRIVATE)
        val lastSeen = prefs.getLong("last_exit_ts", 0L)
        val exits = am.getHistoricalProcessExitReasons(ctx.packageName, 0, 10).filter { it.timestamp > lastSeen }
        if (exits.isEmpty()) return
        prefs.edit().putLong("last_exit_ts", exits.maxOf { it.timestamp }).apply()
        val df = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US)
        val sb = StringBuilder()
        for (e in exits.sortedBy { it.timestamp }) {
            val reason = when (e.reason) {
                android.app.ApplicationExitInfo.REASON_CRASH -> "CRASH (lỗi Kotlin/Java)"
                android.app.ApplicationExitInfo.REASON_CRASH_NATIVE -> "CRASH (lỗi C/C++ – Flutter/thư viện)"
                android.app.ApplicationExitInfo.REASON_ANR -> "ANR (app treo, Android đóng)"
                android.app.ApplicationExitInfo.REASON_LOW_MEMORY -> "Thiếu RAM – Android dọn"
                android.app.ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "Dùng quá nhiều pin/CPU – Android đóng"
                android.app.ApplicationExitInfo.REASON_USER_REQUESTED -> "Người dùng buộc dừng / vuốt tắt"
                android.app.ApplicationExitInfo.REASON_USER_STOPPED -> "Người dùng dừng app"
                android.app.ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "Đổi quyền của app"
                android.app.ApplicationExitInfo.REASON_SIGNALED -> "Bị hệ thống kết thúc (tín hiệu)"
                android.app.ApplicationExitInfo.REASON_EXIT_SELF -> "App tự thoát"
                android.app.ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "Dịch vụ phụ thuộc bị chết"
                android.app.ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "Khởi động thất bại"
                else -> "Khác (mã ${e.reason})"
            }
            sb.append("${df.format(Date(e.timestamp))}  $reason  ${e.description ?: ""}  " +
                "(mức ưu tiên ${e.importance}, RAM ${e.pss / 1024} MB)\n")
            // Đáng báo: crash / treo luôn; bị Android tắt (thiếu RAM, tiết kiệm pin…) khi app đang chạy phiên
            // (đang hiện trên màn hình hoặc có dịch vụ chạy nền: mức ưu tiên ≤ 125)
            // (Crash Kotlin/Java đã được bộ bắt lỗi ở trên ghi nhớ kèm tên lỗi – không ghi trùng lần nữa)
            val crashOrHang = e.reason == android.app.ApplicationExitInfo.REASON_CRASH_NATIVE ||
                e.reason == android.app.ApplicationExitInfo.REASON_ANR ||
                e.reason == android.app.ApplicationExitInfo.REASON_INITIALIZATION_FAILURE
            val killedWhileWorking = e.importance <= 125 && (
                e.reason == android.app.ApplicationExitInfo.REASON_LOW_MEMORY ||
                    e.reason == android.app.ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE ||
                    e.reason == android.app.ApplicationExitInfo.REASON_SIGNALED
                )
            if (crashOrHang || killedWhileWorking) markUnseen(ctx, "${df.format(Date(e.timestamp))}  $reason")
            if (e.reason == android.app.ApplicationExitInfo.REASON_ANR) {
                try {
                    e.traceInputStream?.bufferedReader()?.use { r ->
                        sb.append(r.readText().take(6000)).append("\n")
                    }
                } catch (ignored: Throwable) {
                }
            }
        }
        File(logDir(ctx), "ly_do_app_tat.txt").appendText(sb.toString())
    }
}

/**
 * Bọc kết quả trả về Flutter: chỉ trả lời MỘT lần (trả lời lần hai làm Flutter ném lỗi → app tắt) và luôn trên
 * luồng chính (callback của Android có thể chạy ở luồng khác).
 */
class SafeResult(private val inner: MethodChannel.Result, private val method: String) : MethodChannel.Result {
    private val done = AtomicBoolean(false)
    private val main = Handler(Looper.getMainLooper())

    private fun once(block: () -> Unit) {
        if (!done.compareAndSet(false, true)) {
            Log.w("KoviNative", "Bỏ qua lần trả lời thứ hai của $method")
            return
        }
        val run = Runnable {
            try { block() } catch (e: Throwable) { Log.w("KoviNative", "trả lời $method", e) }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) run.run() else main.post(run)
    }

    override fun success(result: Any?) = once { inner.success(result) }
    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
        once { inner.error(errorCode, errorMessage, errorDetails) }
    override fun notImplemented() = once { inner.notImplemented() }
}
