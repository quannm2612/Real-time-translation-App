package com.kovi.kovi_talk

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.sin

/**
 * Báo lỗi cho người đang đeo tai nghe: hai tiếng bíp (cao → thấp) + rung hai nhịp.
 *
 * - Đang dịch (máy ở chế độ đàm thoại): tiếng bíp phát theo USAGE_VOICE_COMMUNICATION – cùng đường với giọng đọc
 *   bản dịch, nên ra đúng tai nghe Bluetooth đang dùng, và bộ khử vọng trừ nó khỏi micro (Soniox không nghe thấy).
 * - Micro chưa mở (lỗi micro…): phát theo kiểu âm báo – ra tai nghe nếu có, không thì ra loa.
 * - Đang có cuộc gọi điện thoại: không bíp (khỏi chen vào cuộc gọi), chỉ rung.
 * - Rung kiểu "báo thức" để Samsung không chặn khi máy đang để chế độ im lặng / tắt rung chạm.
 * Không bao giờ ném lỗi.
 */
class ErrorAlert(context: Context, private val audioRunning: () -> Boolean) {
    companion object {
        private const val TAG = "KoviAlert"
        private const val RATE = 16000
    }

    private val appContext = context.applicationContext
    private val am = appContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val main = Handler(Looper.getMainLooper())
    private var track: AudioTrack? = null

    fun alert(tone: Boolean): String {
        val parts = mutableListOf<String>()
        parts += if (vibrate()) "rung" else "không rung được"
        parts += when {
            !tone -> "không bíp (được yêu cầu)"
            inCall() -> "không bíp (đang gọi điện)"
            beep() -> if (audioRunning()) "bíp vào tai nghe" else "bíp (âm báo)"
            else -> "không bíp được"
        }
        return parts.joinToString(", ")
    }

    private fun inCall(): Boolean {
        val mode = try { am.mode } catch (e: Exception) { AudioManager.MODE_NORMAL }
        if (mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_RINGTONE) return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && mode == AudioManager.MODE_CALL_SCREENING) return true
        return false
    }

    private fun vibrator(): Vibrator? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (appContext.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            appContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    } catch (e: Exception) {
        null
    }

    private fun vibrate(): Boolean {
        val v = vibrator() ?: return false
        if (!v.hasVibrator()) return false
        return try {
            val effect = VibrationEffect.createWaveform(longArrayOf(0, 300, 150, 300), -1)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                v.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
            } else {
                @Suppress("DEPRECATION")
                v.vibrate(effect, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build())
            }
            true
        } catch (e: Exception) {
            Log.w(TAG, "vibrate", e)
            false
        }
    }

    /** 880 Hz 140 ms – nghỉ 90 ms – 660 Hz 180 ms, có vào/ra nhẹ (không lách tách). */
    private fun tonePcm(): ShortArray {
        val segments = listOf(880.0 to 140, 0.0 to 90, 660.0 to 180)
        val total = segments.sumOf { it.second } * RATE / 1000
        val out = ShortArray(total)
        var pos = 0
        val fade = RATE / 100 // 10 ms
        for ((freq, ms) in segments) {
            val n = ms * RATE / 1000
            for (i in 0 until n) {
                if (freq > 0) {
                    val env = min(1.0, min(i, n - 1 - i).toDouble() / fade)
                    out[pos + i] = (sin(2 * PI * freq * i / RATE) * env * 0.35 * Short.MAX_VALUE).toInt().toShort()
                }
            }
            pos += n
        }
        return out
    }

    private fun beep(): Boolean {
        return try {
            releaseTrack()
            val pcm = tonePcm()
            val usage = if (audioRunning()) AudioAttributes.USAGE_VOICE_COMMUNICATION
            else AudioAttributes.USAGE_ASSISTANCE_SONIFICATION
            val t = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(usage)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build()
                )
                .setBufferSizeInBytes(pcm.size * 2)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()
            t.write(pcm, 0, pcm.size)
            t.play()
            track = t
            val durationMs = pcm.size * 1000L / RATE
            main.postDelayed({ if (track === t) releaseTrack() }, durationMs + 300)
            true
        } catch (e: Exception) {
            Log.w(TAG, "beep", e)
            releaseTrack()
            false
        }
    }

    private fun releaseTrack() {
        val t = track ?: return
        track = null
        try { t.stop() } catch (e: Exception) {}
        try { t.release() } catch (e: Exception) {}
    }
}
