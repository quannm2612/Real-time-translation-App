package com.kovi.kovi_talk

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import java.util.concurrent.Executors

/**
 * Mã hóa Opus 16 kHz một kênh bằng MediaCodec (Android 10+) cho chế độ "âm thanh nhẹ" gửi Soniox (5.33).
 * Thay cho 8 kHz mu-law: Opus ~32 kbps vẫn giữ 16 kHz (mu-law 64 kbps mà chỉ còn 8 kHz, nhận dạng kém hẳn).
 * Mỗi luồng (micro) một bộ mã hóa, đánh số bằng id. Chạy trên một luồng nền riêng, trả kết quả trên luồng chính.
 * Phần Dart (lib/stt/ogg_opus.dart) đóng gói Opus vào Ogg.
 */
class OpusEncoders {
    private class Enc(val codec: MediaCodec) {
        var ptsUs = 0L

        /** Âm thanh đã đưa vào / đã lấy ra (ms; mỗi gói 20 ms) – để biết còn gói nào chưa trả. */
        val owedMs get() = ptsUs / 1000 - gotPackets * 20
        var gotPackets = 0L
        val info = MediaCodec.BufferInfo()
    }

    private val exec = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val encoders = HashMap<Int, Enc>()

    /** Mở bộ mã hóa; trả false nếu máy không có (Android < 10, hoặc hãng bỏ). */
    fun open(id: Int, bitrate: Int, done: (Boolean) -> Unit) = exec.execute {
        val ok = try {
            closeNow(id)
            if (Build.VERSION.SDK_INT < 29) {
                false
            } else {
                val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_OPUS, 16000, 1)
                fmt.setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                fmt.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)
                val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_OPUS)
                try {
                    c.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                    c.start()
                } catch (e: Exception) {
                    c.release()
                    throw e
                }
                encoders[id] = Enc(c)
                true
            }
        } catch (e: Exception) {
            android.util.Log.w("OpusEncoders", "open", e)
            false
        }
        main.post { done(ok) }
    }

    /** PCM 16 bit 16 kHz → các gói Opus đã có (có thể trễ một chút so với âm thanh đưa vào). null = lỗi / chưa mở. */
    fun encode(id: Int, pcm: ByteArray, done: (List<ByteArray>?) -> Unit) = exec.execute {
        val out = ArrayList<ByteArray>()
        val ok = try {
            val enc = encoders[id] ?: throw IllegalStateException("chưa mở")
            var off = 0
            var tries = 0
            while (off < pcm.size && tries < 50) {
                val idx = enc.codec.dequeueInputBuffer(5_000)
                if (idx < 0) {
                    tries++
                    drain(enc, out, 0)
                    continue
                }
                val buf = enc.codec.getInputBuffer(idx) ?: throw IllegalStateException("không có bộ đệm")
                buf.clear()
                val n = minOf(buf.remaining(), pcm.size - off)
                buf.put(pcm, off, n)
                enc.codec.queueInputBuffer(idx, 0, n, enc.ptsUs, 0)
                enc.ptsUs += n / 2 * 1_000_000L / 16000
                off += n
                drain(enc, out, 0)
            }
            // Chờ bộ mã hóa trả nốt gói của phần vừa đưa vào (thường vài ms). Bản cũ chỉ chờ 2 ms: gói chưa xong phải đợi
            // lần sau, âm thanh trễ thêm 100 ms (đo trên máy ảo ở 64 kbps, 5.40).
            val until = System.nanoTime() + 25_000_000L
            while (enc.owedMs >= 20) {
                val left = (until - System.nanoTime()) / 1000
                if (left <= 0) break
                drain(enc, out, left)
            }
            off >= pcm.size
        } catch (e: Exception) {
            android.util.Log.w("OpusEncoders", "encode", e)
            false
        }
        main.post { done(if (ok) out else null) }
    }

    /** Hết âm thanh: báo hết luồng, lấy nốt các gói còn trong bộ mã hóa rồi đóng nó. Lỗi thì trả những gì đã có. */
    fun flush(id: Int, done: (List<ByteArray>) -> Unit) = exec.execute {
        val out = ArrayList<ByteArray>()
        try {
            encoders[id]?.let { enc ->
                val until = System.nanoTime() + 200_000_000L
                var sent = false
                while (!sent && System.nanoTime() < until) {
                    val idx = enc.codec.dequeueInputBuffer(5_000)
                    if (idx >= 0) {
                        enc.codec.queueInputBuffer(idx, 0, 0, enc.ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        sent = true
                    } else {
                        drain(enc, out, 0)
                    }
                }
                while (sent && System.nanoTime() < until) {
                    if (drain(enc, out, 10_000)) break
                }
            }
        } catch (e: Exception) {
            android.util.Log.w("OpusEncoders", "flush", e)
        }
        closeNow(id)
        main.post { done(out) }
    }

    /** Lấy các gói đã mã hóa xong. Trả true khi bộ mã hóa báo hết luồng. */
    private fun drain(enc: Enc, out: ArrayList<ByteArray>, firstTimeoutUs: Long): Boolean {
        var timeout = firstTimeoutUs
        while (true) {
            val i = enc.codec.dequeueOutputBuffer(enc.info, timeout)
            timeout = 0
            if (i >= 0) {
                val isConfig = enc.info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (!isConfig && enc.info.size > 0) {
                    val b = enc.codec.getOutputBuffer(i)
                    if (b != null) {
                        val bytes = ByteArray(enc.info.size)
                        b.position(enc.info.offset)
                        b.get(bytes)
                        out.add(bytes)
                        enc.gotPackets++
                    }
                }
                val eos = enc.info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                enc.codec.releaseOutputBuffer(i, false)
                if (eos) return true
            } else if (i == MediaCodec.INFO_TRY_AGAIN_LATER) {
                return false
            }
            // INFO_OUTPUT_FORMAT_CHANGED…: đọc tiếp
        }
    }

    fun close(id: Int) = exec.execute { closeNow(id) }

    fun closeAll() = exec.execute { for (id in encoders.keys.toList()) closeNow(id) }

    private fun closeNow(id: Int) {
        val e = encoders.remove(id) ?: return
        try { e.codec.stop() } catch (_: Exception) {}
        try { e.codec.release() } catch (_: Exception) {}
    }
}
