package com.kovi.kovi_talk

import android.content.Context
import android.media.AudioAttributes
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import android.util.Log
import java.util.Locale

/**
 * Đọc bản dịch bằng giọng có sẵn của Android.
 *
 * - Ưu tiên bộ đọc Google (có cả tiếng Việt và tiếng Hàn); không có thì dùng bộ đọc mặc định của máy.
 * - Phát theo đường âm thanh đàm thoại (USAGE_VOICE_COMMUNICATION) để ra đúng tai nghe Bluetooth
 *   đang dùng cho micro, và để bộ khử vọng của máy biết tiếng này mà trừ ra khỏi micro.
 * - Các câu xếp hàng đọc lần lượt (QUEUE_ADD), không đọc chồng lên nhau.
 * - Tự khởi tạo lại: Android (nhất là Samsung khi thiếu RAM / khi cập nhật Google TTS) có thể tắt dịch vụ
 *   đọc giữa phiên → speak() báo lỗi mãi. Gặp lỗi đó thì tạo lại bộ đọc, đặt lại ngôn ngữ/giọng, đọc tiếp.
 */
class TtsEngine(context: Context, private val onEvent: (Map<String, Any?>) -> Unit) {
    companion object {
        private const val TAG = "KoviTts"
        private const val GOOGLE_ENGINE = "com.google.android.tts"
        private const val MIN_REINIT_GAP_MS = 5000L
    }

    private val appContext = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var ready = false
    private var initDone = false
    private var triedDefault = false
    private val waiting = mutableListOf<(Boolean) -> Unit>()

    /** Ghi nhớ để đặt lại sau khi khởi tạo lại bộ đọc. */
    private var lastLang: String? = null
    private var lastVoice: String? = null
    private var lastReinitMs = 0L
    var reinits = 0
        private set

    init {
        create(GOOGLE_ENGINE)
    }

    private fun create(engine: String?) {
        initDone = false
        // Tùy phiên bản Android, OnInitListener có thể chạy trên luồng khác; mọi trạng thái (waiting, ready, tts…)
        // chỉ được đụng tới trên luồng chính (DE_XUAT_SUA_LOI_V523 mục 1.1)
        val listener = TextToSpeech.OnInitListener { status -> main.post { onInit(status) } }
        tts = try {
            if (engine == null) TextToSpeech(appContext, listener) else TextToSpeech(appContext, listener, engine)
        } catch (e: Exception) {
            Log.w(TAG, "Không tạo được bộ đọc", e)
            ready = false
            initDone = true
            null
        }
    }

    private fun onInit(status: Int) {
        if (status == TextToSpeech.SUCCESS) {
            ready = true
            configure()
            finishInit(true)
        } else if (!triedDefault) {
            // Máy không có bộ đọc Google → thử bộ đọc mặc định
            triedDefault = true
            try { tts?.shutdown() } catch (e: Exception) { Log.w(TAG, "shutdown", e) }
            create(null)
        } else {
            ready = false
            finishInit(false)
        }
    }

    private fun finishInit(ok: Boolean) {
        initDone = true
        val callbacks = waiting.toList()
        waiting.clear()
        callbacks.forEach {
            try { it(ok) } catch (e: Exception) { Log.w(TAG, "init callback", e) }
        }
    }

    /**
     * Tạo lại bộ đọc (dịch vụ đọc bị tắt). Các câu đang chờ đọc được đưa vào [then] sau khi khởi tạo xong.
     * Giới hạn 1 lần / 5 giây để không lặp vô hạn khi máy thật sự không có bộ đọc.
     */
    private fun reinit(reason: String, then: ((Boolean) -> Unit)? = null) {
        val now = System.currentTimeMillis()
        if (!initDone) {
            // Đang khởi tạo: chỉ cần chờ
            then?.let { waiting.add(it) }
            return
        }
        if (now - lastReinitMs < MIN_REINIT_GAP_MS) {
            then?.invoke(ready)
            return
        }
        Log.w(TAG, "Khởi tạo lại bộ đọc: $reason")
        lastReinitMs = now
        reinits++
        onEvent(mapOf("id" to null, "state" to "reinit", "reason" to reason))
        try { tts?.shutdown() } catch (e: Exception) { Log.w(TAG, "shutdown", e) }
        tts = null
        ready = false
        triedDefault = false
        // Khôi phục ngôn ngữ / giọng TRƯỚC khi đọc lại câu đang chờ. Bản cũ thêm [then] trước → câu đó bị đọc bằng
        // ngôn ngữ mặc định của máy (thường là tiếng Anh) (DE_XUAT_SUA_LOI_V523 mục 1.1)
        waiting.add { ok -> if (ok) restoreLanguageAndVoice() }
        then?.let { waiting.add(it) }
        create(GOOGLE_ENGINE)
    }

    private fun restoreLanguageAndVoice() {
        val t = tts ?: return
        lastLang?.let { lang ->
            try { t.setLanguage(Locale.forLanguageTag(lang)) } catch (e: Exception) { Log.w(TAG, "setLanguage", e) }
        }
        lastVoice?.let { name ->
            try {
                t.voices?.firstOrNull { it.name == name }?.let { t.setVoice(it) }
            } catch (e: Exception) {
                Log.w(TAG, "setVoice", e)
            }
        }
    }

    private fun configure() {
        val t = tts ?: return
        t.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
        )
        t.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) = report(utteranceId, "start")

            override fun onDone(utteranceId: String?) = report(utteranceId, "done")

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) = report(utteranceId, "error")

            override fun onError(utteranceId: String?, errorCode: Int) =
                report(utteranceId, "error", errorCode)

            override fun onStop(utteranceId: String?, interrupted: Boolean) =
                report(utteranceId, "stopped", interrupted = interrupted)
        })
    }

    /** Chọn ngôn ngữ đọc. Trả về "ok", "missing_data", "not_supported" hoặc "no_engine". */
    fun prepare(lang: String, reply: (String) -> Unit) {
        // Chế độ một máy đổi qua lại hai ngôn ngữ: giọng đã nhớ là của ngôn ngữ kia thì không được đặt lại sau khi
        // khởi tạo lại bộ đọc (câu tiếng Hàn sẽ bị đọc bằng giọng Việt)
        if (lang != lastLang) lastVoice = null
        lastLang = lang
        var retried = false
        lateinit var run: (Boolean) -> Unit
        run = { ok ->
            val t = tts
            if (!ok || t == null) {
                reply("no_engine")
            } else {
                val code = try {
                    t.setLanguage(Locale.forLanguageTag(lang))
                } catch (e: Exception) {
                    TextToSpeech.ERROR
                }
                // Dịch vụ đọc bị Android tắt thì setLanguage cũng trả "không hỗ trợ ngôn ngữ"; khi đó danh sách giọng
                // là null. Nối lại rồi thử một lần nữa, đừng báo nhầm là máy thiếu giọng.
                val lost = code < 0 && code != TextToSpeech.LANG_MISSING_DATA &&
                    (try { t.voices } catch (e: Exception) { null }) == null
                if (lost && !retried) {
                    retried = true
                    reinit("mất kết nối với dịch vụ đọc", run)
                } else {
                    reply(
                        when {
                            lost || code == TextToSpeech.ERROR -> "no_engine"
                            code == TextToSpeech.LANG_MISSING_DATA -> "missing_data"
                            code == TextToSpeech.LANG_NOT_SUPPORTED -> "not_supported"
                            else -> "ok"
                        }
                    )
                }
            }
        }
        when {
            !initDone -> waiting.add(run)
            // Lần khởi tạo trước thất bại (ví dụ máy vừa khởi động, Google TTS chưa sẵn sàng) → thử lại
            !ready -> {
                lastReinitMs = 0
                reinit("chưa có bộ đọc", run)
            }
            else -> run(true)
        }
    }

    /**
     * Các giọng đọc đã cài cho một ngôn ngữ. Android không cho biết giọng nam hay nữ,
     * nên người dùng nghe thử rồi chọn. Giọng "cần mạng" chỉ đọc được khi máy có internet.
     */
    fun voices(lang: String): List<Map<String, Any?>> {
        val t = tts ?: return emptyList()
        if (!ready) return emptyList()
        val all = try {
            t.voices
        } catch (e: Exception) {
            null
        } ?: return emptyList()
        val wanted = Locale.forLanguageTag(lang).language
        val current = try { t.voice?.name } catch (e: Exception) { null }
        return all
            .filter { v ->
                v.locale.language == wanted &&
                    v.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true
            }
            .sortedWith(compareBy<Voice>({ it.isNetworkConnectionRequired }, { it.name }))
            .map { v ->
                mapOf(
                    "name" to v.name,
                    "network" to v.isNetworkConnectionRequired,
                    "quality" to v.quality,
                    "selected" to (v.name == current),
                )
            }
    }

    fun setVoice(name: String): Boolean {
        val t = tts ?: return false
        val v = try {
            t.voices?.firstOrNull { it.name == name }
        } catch (e: Exception) {
            null
        } ?: return false
        val ok = try { t.setVoice(v) == TextToSpeech.SUCCESS } catch (e: Exception) { false }
        if (ok) lastVoice = name
        return ok
    }

    /** Nghe thử: dừng câu đang đọc và đọc ngay câu mẫu. */
    fun preview(text: String, rate: Float) {
        val t = tts
        if (!ready || t == null) return
        try {
            t.setSpeechRate(rate)
            t.speak(text, TextToSpeech.QUEUE_FLUSH, Bundle(), "preview")
        } catch (e: Exception) {
            Log.w(TAG, "preview", e)
        }
    }

    // Dart owns the queue. Only one utterance may be in flight, including during reinit.
    private var generation = 0L
    private var activeAttempt: String? = null
    private var captionId: String? = null

    private fun report(token: String?, state: String, code: Int? = null, interrupted: Boolean = false) {
        main.post {
            val preview = token == "preview"
            if (!preview && (token == null || token != activeAttempt)) return@post
            val id = if (preview) token else captionId
            if (!preview && state != "start") activeAttempt = null
            onEvent(mapOf("id" to id, "state" to state, "code" to code, "interrupted" to interrupted))
            if (code == TextToSpeech.ERROR_SERVICE) reinit("lỗi dịch vụ đọc ($code)")
        }
    }

    fun speak(text: String, id: String, rate: Float, canPlay: () -> Boolean) {
        val request = ++generation
        activeAttempt = null
        captionId = id

        fun submit(retried: Boolean) {
            if (generation != request) return
            val token = "$request-$retried"
            activeAttempt = token
            if (!runCatching { canPlay() }.getOrDefault(false)) {
                report(token, "stopped")
                return
            }
            val engine = tts
            val result = if (!ready || engine == null) TextToSpeech.ERROR else try {
                engine.setSpeechRate(rate)
                engine.speak(text, TextToSpeech.QUEUE_ADD, Bundle(), token)
            } catch (e: Exception) {
                Log.w(TAG, "speak", e)
                TextToSpeech.ERROR
            }
            if (result == TextToSpeech.SUCCESS) return
            if (retried) {
                report(token, "error", result)
                return
            }
            activeAttempt = null
            onEvent(mapOf("id" to id, "state" to "retrying"))
            reinit("speak báo lỗi $result") { ok ->
                if (generation == request) {
                    if (ok) submit(true)
                    else onEvent(mapOf("id" to id, "state" to "error", "code" to result))
                }
            }
        }
        submit(false)
    }

    fun stop() {
        generation++
        activeAttempt = null
        try { tts?.stop() } catch (e: Exception) { Log.w(TAG, "stop", e) }
    }

    fun shutdown() {
        stop()
        try { tts?.shutdown() } catch (e: Exception) { Log.w(TAG, "shutdown", e) }
        tts = null
        ready = false
    }
}
