package com.kovi.kovi_talk

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioRouting
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log
import java.util.concurrent.LinkedBlockingDeque
import java.util.concurrent.TimeUnit

/**
 * Thu âm và phát âm thanh ở chế độ đàm thoại, 16 kHz mono PCM 16-bit.
 *
 * - Tự chọn tai nghe Bluetooth (BLE Audio hoặc Bluetooth thường) làm micro và loa.
 *   Không có tai nghe → dùng tai nghe có dây, hoặc micro và loa ngoài của điện thoại.
 * - Mỗi gói thu âm dài 100 ms (3.200 byte) được trả về qua [onMic].
 * - Hàng đợi phát giữ tối đa 500 ms: mạng chậm làm dồn gói thì bỏ gói cũ nhất,
 *   để độ trễ không tăng dần theo thời gian.
 */
class AudioEngine(
    context: Context,
    private val onMic: (ByteArray) -> Unit,
    /** Báo trạng thái: phone_call (có cuộc gọi, tạm dừng), resumed, mic_silenced, mic_ok */
    private val onState: (String) -> Unit = {},
) {
    companion object {
        const val SAMPLE_RATE = 16000
        const val CHUNK_BYTES = 3200 // 100 ms
        const val MAX_QUEUE_CHUNKS = 5 // 500 ms
        private const val TAG = "KoviAudio"
    }

    private val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var record: AudioRecord? = null
    private var track: AudioTrack? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    private var captureThread: Thread? = null
    private var playThread: Thread? = null
    private val playQueue = LinkedBlockingDeque<ByteArray>()

    @Volatile private var running = false
    /** Micro + loa đang chạy (máy ở chế độ đàm thoại). */
    val isRunning: Boolean get() = running
    @Volatile private var droppedChunks = 0
    private var usedLegacySco = false
    private var usedLegacySpeaker = false
    private val handler = Handler(Looper.getMainLooper())

    private var pausedForCall = false
    private var micSilenced = false

    /** Mốc thời gian gói micro gần nhất (để phát hiện micro "chết" mà không báo lỗi). */
    @Volatile private var lastFrameMs = 0L

    /** Luồng thu/phát báo hỏng hẳn (ERROR_DEAD_OBJECT, lỗi liên tục) → watchdog mở lại âm thanh. */
    @Volatile private var captureBroken = false
    @Volatile private var playBroken = false
    private var lastRestartMs = 0L
    var restarts = 0
        private set

    /** Số lần mở lại thất bại liên tiếp → giãn dần thời gian thử lại (3, 6, 12, 15 giây…), để khi app khác
     *  (gọi Zalo/Kakao…) đang giữ micro thì không liên tục đổi chế độ âm thanh làm phiền cuộc gọi đó. */
    private var failedRestarts = 0

    /** Mở lại thất bại (micro bị app khác giữ…) → thử lại sau vài giây. */
    private val retryStart = Runnable { restartAudio("thử lại sau lỗi") }

    /**
     * Kiểm tra mỗi 2 giây: cuộc gọi đến/đi (tạm dừng), hệ thống làm mất chế độ đàm thoại
     * (đặt lại và chọn lại tai nghe), micro bị app khác chiếm, ghi âm bị dừng bất thường.
     */
    private val watchdog = object : Runnable {
        override fun run() {
            if (!running) return
            try {
                checkHealth()
            } catch (e: Exception) {
                Log.w(TAG, "checkHealth", e)
            }
            handler.postDelayed(this, 2000)
        }
    }

    /** Thiết bị người dùng tự chọn trong màn hình Chẩn đoán (null = tự động). */
    private var preferredDeviceId: Int? = null

    /** Tai nghe nối hoặc ngắt giữa phiên → chọn lại thiết bị (trước đây chỉ chọn một lần lúc bắt đầu). */
    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
            onDevicesChanged(added = true)
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
            onDevicesChanged(added = false)
        }
    }

    /**
     * Tai nghe Bluetooth bật lại thường nối phần "nghe nhạc" trước, phần "cuộc gọi" (có micro) 1–3 giây sau
     * (Samsung). Bản cũ chỉ chọn lại một lần sau 0,4 giây → phần cuộc gọi chưa sẵn sàng → kẹt ở loa điện thoại
     * tới khi người dùng bấm "tìm lại". Giờ thử lại sau 0,4 / 1,5 / 3,5 / 7 giây, và watchdog còn kiểm tra mỗi
     * 2 giây ([ensureHeadset]).
     */
    private var reselectRound = 0
    private val reselectBurst = object : Runnable {
        override fun run() {
            if (!running) return
            selectDevice()
            reselectRound++
            val next = when (reselectRound) {
                1 -> 1100L
                2 -> 2000L
                3 -> 3500L
                else -> return
            }
            handler.postDelayed(this, next)
        }
    }

    private fun onDevicesChanged(added: Boolean) {
        if (!running) return
        handler.removeCallbacks(reselectBurst)
        reselectRound = 0
        switchMisses = 0
        if (added) armMicCheck()
        handler.postDelayed(reselectBurst, 400)
    }

    /** Số lần liên tiếp watchdog thấy tai nghe đã sẵn sàng mà máy chưa dùng (để giãn nhịp thử). */
    private var switchMisses = 0

    /** Vừa chuyển sang tai nghe: kiểm tra micro có chuyển theo không (một số máy chỉ chuyển loa). */
    private var micCheckArmed = false
    private var micOffTicks = 0

    private fun armMicCheck() {
        micCheckArmed = true
        micOffTicks = 0
    }

    /** "communication" (lọc ồn + khử vọng của chế độ đàm thoại) hoặc "recognition" (âm thanh gốc cho nhận dạng) */
    private var sourceMode = "communication"

    /** Chế độ một máy (hai người dùng chung điện thoại): luôn dùng loa ngoài + micro điện thoại, kể cả khi có tai nghe. */
    private var forceSpeaker = false

    @SuppressLint("MissingPermission")
    fun start(source: String = "communication", speaker: Boolean = false): Map<String, Any?> {
        sourceMode = if (source == "recognition") "recognition" else "communication"
        forceSpeaker = speaker
        handler.removeCallbacks(retryStart)
        if (running) return route()
        am.mode = AudioManager.MODE_IN_COMMUNICATION
        selectDevice()

        var rec: AudioRecord? = null
        var trk: AudioTrack? = null
        try {
            val minRec = AudioRecord.getMinBufferSize(
                SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT
            )
            val audioSource = if (sourceMode == "recognition") {
                MediaRecorder.AudioSource.VOICE_RECOGNITION
            } else {
                MediaRecorder.AudioSource.VOICE_COMMUNICATION
            }
            rec = AudioRecord(
                audioSource,
                SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minRec, CHUNK_BYTES * 4)
            )
            if (rec.state != AudioRecord.STATE_INITIALIZED) {
                throw IllegalStateException("Không mở được micro (chưa cấp quyền ghi âm, hoặc app khác đang giữ micro)")
            }
            // Chế độ đàm thoại đã có sẵn lọc ồn; KHÔNG bật thêm bộ lọc ồn thứ hai (lọc chồng làm méo tiếng,
            // giảm độ chính xác nhận dạng). Chỉ giữ khử vọng để tiếng đọc bản dịch không lọt vào micro.
            if (sourceMode == "communication" && AcousticEchoCanceler.isAvailable()) {
                try {
                    echoCanceler = AcousticEchoCanceler.create(rec.audioSessionId)?.also { it.setEnabled(true) }
                } catch (e: Exception) {
                    Log.w(TAG, "AcousticEchoCanceler", e)
                }
            }

            val minPlay = AudioTrack.getMinBufferSize(
                SAMPLE_RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT
            )
            trk = AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(SAMPLE_RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .build()
                )
                .setBufferSizeInBytes(maxOf(minPlay, CHUNK_BYTES * 2))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            rec.addOnRoutingChangedListener(micRouteListener, handler)
            rec.startRecording()
            trk.play()
        } catch (e: Exception) {
            // Không để rò micro/loa hoặc kẹt ở chế độ đàm thoại khi mở thất bại giữa chừng
            try { echoCanceler?.release() } catch (ignored: Exception) {}
            echoCanceler = null
            try { rec?.release() } catch (ignored: Exception) {}
            try { trk?.release() } catch (ignored: Exception) {}
            restoreRouting()
            throw if (e is IllegalStateException) e else IllegalStateException("Không mở được âm thanh: ${e.message}", e)
        }

        record = rec
        track = trk
        droppedChunks = 0
        playQueue.clear()
        captureBroken = false
        playBroken = false
        lastFrameMs = System.currentTimeMillis()
        running = true
        captureThread = Thread({ captureLoop(rec) }, "kovi-capture").also { it.start() }
        playThread = Thread({ playLoop(trk) }, "kovi-play").also { it.start() }
        try {
            am.registerAudioDeviceCallback(deviceCallback, handler)
        } catch (e: Exception) {
            Log.w(TAG, "registerAudioDeviceCallback", e)
        }
        // Tai nghe đôi khi chưa sẵn sàng ngay khi máy vừa chuyển sang chế độ đàm thoại → thử lại
        handler.postDelayed({ if (running) selectDevice() }, 1500)
        handler.postDelayed({ if (running) selectDevice() }, 4000)
        handler.postDelayed(watchdog, 2000)
        return route()
    }

    /**
     * Mở lại micro + loa từ đầu (giữ thiết bị người dùng đã chọn). Dùng khi micro "chết" (tai nghe nối lại,
     * dịch vụ âm thanh của Android khởi động lại, sau cuộc gọi…). Thất bại thì tự thử lại sau 3 giây.
     */
    private fun restartAudio(reason: String) {
        Log.i(TAG, "Mở lại âm thanh: $reason")
        lastRestartMs = System.currentTimeMillis()
        restarts++
        try { stop() } catch (e: Exception) { Log.w(TAG, "stop trước khi mở lại", e) }
        try {
            start(sourceMode, forceSpeaker)
            failedRestarts = 0
            onState("audio_restarted:$reason")
        } catch (e: Exception) {
            Log.w(TAG, "Mở lại âm thanh thất bại", e)
            failedRestarts++
            val delay = minOf(3000L shl minOf(failedRestarts - 1, 3), 15000L)
            onState("audio_failed:${e.message ?: e}")
            handler.postDelayed(retryStart, delay)
        }
    }

    fun stop() {
        handler.removeCallbacksAndMessages(null) // kể cả lệnh "thử lại" đang chờ
        if (!running && record == null) return
        running = false
        try { am.unregisterAudioDeviceCallback(deviceCallback) } catch (e: Exception) { Log.w(TAG, "unregister", e) }
        // Dừng micro / loa TRƯỚC rồi mới chờ hai luồng thoát: AudioRecord.read() / AudioTrack.write() đang chặn sẽ trả
        // về ngay. Bản cũ chờ trước (tới 2 × 0,5 giây trên luồng chính khi phần âm thanh của máy bị kẹt) rồi mới dừng,
        // và nếu luồng vẫn chưa thoát thì release() lúc luồng còn đang đọc → có thể sập ở phần mã gốc
        // (DE_XUAT_SUA_LOI_V523 mục 2.3).
        try { record?.stop() } catch (e: Exception) { Log.w(TAG, "record.stop", e) }
        try { track?.pause(); track?.flush(); track?.stop() } catch (e: Exception) { Log.w(TAG, "track.stop", e) }
        playThread?.interrupt() // đang chờ âm thanh tới (playLoop)
        captureThread?.join(500)
        playThread?.join(500)
        captureThread = null
        playThread = null
        try { echoCanceler?.release() } catch (e: Exception) { Log.w(TAG, "aec.release", e) }
        try { noiseSuppressor?.release() } catch (e: Exception) { Log.w(TAG, "ns.release", e) }
        echoCanceler = null
        noiseSuppressor = null
        try { record?.release() } catch (e: Exception) { Log.w(TAG, "record.release", e) }
        try { track?.release() } catch (e: Exception) { Log.w(TAG, "track.release", e) }
        record = null
        track = null
        playQueue.clear()
        restoreRouting()
    }

    /** Đưa một gói PCM nhận được vào hàng đợi phát. */
    fun play(bytes: ByteArray) {
        if (!running) return
        playQueue.offerLast(bytes)
        while (playQueue.size > MAX_QUEUE_CHUNKS) {
            playQueue.pollFirst()
            droppedChunks++
        }
    }

    /** Thiết bị đang dùng để thu và phát, kèm số liệu hàng đợi phát và danh sách thiết bị có thể chọn. */
    // Check again after asynchronous TTS recovery, immediately before playback.
    fun canPlayTranslation(allowSpeaker: Boolean): Boolean =
        !pausedForCall && (allowSpeaker || (running && isHeadset(currentOutput())))

    fun route(): Map<String, Any?> {
        val input = record?.routedDevice
        val comm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) am.communicationDevice else null
        val output = track?.routedDevice ?: comm
        val devices = candidateDevices().map { d ->
            mapOf(
                "id" to d.id,
                "name" to describe(d),
                "bluetooth" to isBluetooth(d),
                "selected" to (comm?.id == d.id),
            )
        }
        return mapOf(
            "running" to running,
            "input" to describe(input),
            "output" to describe(output),
            "bluetooth" to (isBluetooth(input) || isBluetooth(output) || isBluetooth(comm)),
            "headset" to (isHeadset(output) || isHeadset(comm)),
            // Cùng điều kiện với canPlayTranslation(): bộ đọc phát theo kênh đàm thoại, không theo loa của app
            "tts_headset" to (running && isHeadset(currentOutput())),
            "paused_for_call" to pausedForCall,
            "queued" to playQueue.size,
            "dropped" to droppedChunks,
            "devices" to devices,
            "sdk" to Build.VERSION.SDK_INT,
            "preferred" to preferredDeviceId,
            "source" to sourceMode,
            "restarts" to restarts,
            "mic_kind" to micKind(),
        )
    }

    /**
     * Tiếng đang thu từ đâu: "headset" (micro tai nghe), "chosen" (micro điện thoại, đúng ý người dùng: chế độ một
     * máy, tự chọn loa điện thoại, tai nghe dây không có micro), "device" (micro điện thoại chỉ vì tai nghe chưa sẵn
     * sàng). Bản 5.42: "device" thì app chưa dịch – máy có thể đang nằm trong túi, thu toàn tiếng linh tinh.
     */
    private fun micKind(): String {
        val input = record?.routedDevice
        val onPhone = if (input == null) !isHeadset(currentOutput()) else input.type == AudioDeviceInfo.TYPE_BUILTIN_MIC
        if (!onPhone) return "headset"
        if (forceSpeaker) return "chosen"
        val devices = candidateDevices()
        val preferred = devices.firstOrNull { it.id == preferredDeviceId }
        if (preferred != null && !isHeadset(preferred)) return "chosen"
        val wiredNoMic = track?.routedDevice?.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES
        return if (wiredNoMic) "chosen" else "device"
    }

    /** Báo ngay khi micro đổi giữa tai nghe và điện thoại (Dart chỉ hỏi lại mỗi 1–3 giây). */
    private val micRouteListener = AudioRouting.OnRoutingChangedListener { onState("mic_route:${micKind()}") }

    private fun isCallMode(mode: Int): Boolean {
        if (mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_RINGTONE) return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && mode == AudioManager.MODE_CALL_SCREENING) return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && mode == AudioManager.MODE_CALL_REDIRECT) return true
        return false
    }

    private fun checkHealth() {
        val mode = am.mode
        if (isCallMode(mode)) {
            if (!pausedForCall) {
                pausedForCall = true
                onState("phone_call")
            }
            return
        }
        if (pausedForCall) {
            pausedForCall = false
            onState("resumed")
            // Sau cuộc gọi, Samsung hay để micro "câm" hoặc đổi đường âm thanh → mở lại cho chắc
            handler.post { if (running) restartAudio("hết cuộc gọi") }
            return
        }
        val now = System.currentTimeMillis()
        val stalled = now - lastFrameMs > 4000
        if ((captureBroken || playBroken || stalled) && now - lastRestartMs > 5000) {
            val why = when {
                captureBroken -> "micro báo lỗi"
                playBroken -> "loa báo lỗi"
                else -> "micro im bặt ${(now - lastFrameMs) / 1000} giây"
            }
            handler.post { if (running) restartAudio(why) }
            return
        }
        if (mode != AudioManager.MODE_IN_COMMUNICATION) {
            Log.i(TAG, "Chế độ âm thanh bị đổi ($mode) → đặt lại chế độ đàm thoại")
            am.mode = AudioManager.MODE_IN_COMMUNICATION
            selectDevice()
        }
        try { ensureHeadset() } catch (e: Exception) { Log.w(TAG, "ensureHeadset", e) }
        try { checkMicRoute() } catch (e: Exception) { Log.w(TAG, "checkMicRoute", e) }
        val rec = record ?: return
        if (rec.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            try {
                rec.startRecording()
            } catch (e: Exception) {
                Log.w(TAG, "startRecording lại", e)
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val silenced = rec.activeRecordingConfiguration?.isClientSilenced == true
            if (silenced != micSilenced) {
                micSilenced = silenced
                onState(if (silenced) "mic_silenced" else "mic_ok")
            }
        }
    }

    /** Người dùng tự chọn thiết bị (id), hoặc null để quay về tự động. */
    fun selectPreferred(id: Int?) {
        preferredDeviceId = id
        switchMisses = 0
        if (running) {
            armMicCheck()
            selectDevice()
        }
    }

    /** Thử tìm lại tai nghe ngay. */
    fun reselect() {
        if (running) {
            switchMisses = 0
            bounces = 0
            ineffectiveSwitches = 0
            stuckRestarts = 0
            stuckReported = false
            armMicCheck()
            selectDevice()
        }
    }

    private val headsetPriority: List<Int>
        get() = listOfNotNull(
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) AudioDeviceInfo.TYPE_BLE_HEADSET else null,
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) AudioDeviceInfo.TYPE_HEARING_AID else null,
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_USB_HEADSET,
        )

    /**
     * Thiết bị máy NÊN dùng mà đang CHƯA dùng (null = đang đúng). Chỉ báo khi đang ở loa / micro điện thoại mà đã
     * có tai nghe sẵn sàng, hoặc thiết bị người dùng tự chọn có mặt mà chưa được dùng. Đang dùng một tai nghe thì
     * không đổi (tránh nhảy qua lại giữa hai kiểu nối của cùng một tai nghe). Người dùng tự chọn "Loa điện thoại"
     * thì giữ loa.
     */
    @Suppress("DEPRECATION")
    private fun wantedDevice(): AudioDeviceInfo? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = am.availableCommunicationDevices
            val current = am.communicationDevice
            val preferred = devices.firstOrNull { it.id == preferredDeviceId }
            if (preferred != null) return if (current?.id == preferred.id) null else preferred
            if (isHeadset(current)) return null
            return headsetPriority.firstNotNullOfOrNull { t -> devices.firstOrNull { it.type == t } }
        }
        val bt = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .firstOrNull { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO } ?: return null
        return if (usedLegacySco && am.isBluetoothScoOn) null else bt
    }

    /** Watchdog (mỗi 2 giây): tai nghe đã sẵn sàng mà máy vẫn dùng loa điện thoại → tự chuyển sang tai nghe. */
    private fun ensureHeadset() {
        if (forceSpeaker) {
            selectDevice() // đang đúng loa ngoài thì không làm gì
            return
        }
        val now = System.currentTimeMillis()
        val onHeadset = isHeadset(currentOutput())
        if (onHeadset) {
            if (headsetSteadySinceMs == 0L) headsetSteadySinceMs = now
            headsetSeenMs = now
        } else {
            headsetSteadySinceMs = 0L
        }
        val want = wantedDevice()
        if (want == null) {
            switchMisses = 0
            ineffectiveSwitches = 0
            if (onHeadset && now - headsetSteadySinceMs > 20000) {
                stuckRestarts = 0 // tai nghe chạy ổn 20 giây → lần kẹt sau lại được mở lại âm thanh
                stuckReported = false
            }
            if (!isHeadset(currentOutput())) {
                bounces = 0 // không có tai nghe nào: lần nối lại sau là nối thật, thử ngay
            } else if (bounces > 0 && now - lastAutoSwitchMs > 20000) {
                bounces = 0 // tai nghe giữ được 20 giây → hết "nhả"
            }
            return
        }
        switchMisses++
        // Máy thử nghiệm thật (Galaxy S20 FE + Galaxy Buds, bản 5.19): vừa chuyển sang tai nghe ~1 giây thì Android /
        // tai nghe lại trả âm thanh về loa thoại điện thoại (tai nghe đang tháo khỏi tai, sóng Bluetooth chập chờn…)
        // → app chuyển lại mỗi 2 giây suốt 1,5 phút, âm thanh nhảy qua lại liên tục. Giờ: tai nghe "nhả" ngay sau
        // khi được chọn (dưới 15 giây) thì giãn thời gian thử lại 4, 8, 16, 30 giây.
        if (switchMisses == 1 && lastAutoSwitchMs > 0 && now - lastAutoSwitchMs < 15000) {
            bounces++
            val wait = bounceWaitMs()
            Log.i(TAG, "Tai nghe trả âm thanh về điện thoại (lần $bounces) → thử lại sau ${wait / 1000} giây")
            onState("headset_bounce:${wait / 1000}")
        }
        if (bounces > 0 && now - lastAutoSwitchMs < bounceWaitMs()) return
        // 10 lần đầu (20 giây) thử mỗi 2 giây; sau đó mỗi 10 giây (tai nghe báo có mà không chọn được)
        if (switchMisses > 10 && switchMisses % 5 != 0) return
        // Máy thật 29/11 18:54 (Galaxy S20 FE + Galaxy Buds, ngay sau một cuộc gọi điện thoại): Android nhận lệnh
        // chuyển sang tai nghe (báo thành công) nhưng âm thanh vẫn ở loa thoại điện thoại – app thử lại mỗi 30 giây
        // suốt 16 phút mà không lần nào ăn; phiên mới (mở âm thanh từ đầu) thì chạy ngay. Giờ: 3 lần chuyển liền
        // nhau mà âm thanh không hề sang tai nghe → mở lại micro + loa từ đầu (tối đa 2 lần), vẫn không được thì
        // báo người dùng tắt/bật Bluetooth tai nghe.
        if (lastAutoSwitchMs > 0 && headsetSeenMs < lastAutoSwitchMs) ineffectiveSwitches++ else ineffectiveSwitches = 0
        if (ineffectiveSwitches >= 3) {
            if (stuckRestarts < 2 && now - lastRestartMs > 15000) {
                stuckRestarts++
                ineffectiveSwitches = 0
                lastAutoSwitchMs = 0L
                bounces = 0
                switchMisses = 0
                Log.i(TAG, "Chuyển sang tai nghe 3 lần không ăn → mở lại âm thanh (lần $stuckRestarts)")
                onState("headset_stuck_restart:$stuckRestarts")
                handler.post { if (running) restartAudio("tai nghe không nhận âm thanh") }
                return
            }
            if (stuckRestarts >= 2 && !stuckReported) {
                stuckReported = true
                onState("headset_stuck")
            }
        }
        Log.i(TAG, "Tai nghe đã sẵn sàng nhưng máy chưa dùng → chuyển sang ${describe(want)}")
        if (switchMisses == 1) armMicCheck()
        lastAutoSwitchMs = now
        selectDevice()
        // Kiểm tra lại sau 0,7 giây: tai nghe "nhả" ngay (bounce) khác với lệnh chuyển không có tác dụng gì
        handler.postDelayed({ if (running && isHeadset(currentOutput())) headsetSeenMs = System.currentTimeMillis() }, 700)
    }

    /** Lần gần nhất thấy âm thanh đang ra tai nghe; số lần tự chuyển liền nhau mà âm thanh không sang tai nghe. */
    private var headsetSeenMs = 0L
    private var headsetSteadySinceMs = 0L
    private var ineffectiveSwitches = 0

    /** Số lần đã mở lại âm thanh vì tai nghe kẹt (trong một lần kẹt); đã báo người dùng chưa. */
    private var stuckRestarts = 0
    private var stuckReported = false

    /** Lần watchdog tự chuyển sang tai nghe gần nhất; số lần liên tiếp tai nghe "nhả" ngay sau đó. */
    private var lastAutoSwitchMs = 0L
    private var bounces = 0

    private fun bounceWaitMs(): Long = if (bounces <= 0) 0L else minOf(2000L shl minOf(bounces, 4), 30000L)

    private fun currentOutput(): AudioDeviceInfo? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) am.communicationDevice else track?.routedDevice

    /**
     * Một số máy chuyển loa sang tai nghe nhưng micro vẫn thu bằng micro điện thoại (không báo lỗi gì).
     * Vừa chuyển sang tai nghe mà ~4 giây sau micro vẫn ở điện thoại → mở lại micro + loa một lần.
     */
    private fun checkMicRoute() {
        if (!micCheckArmed) return
        val rec = record ?: return
        val out = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) am.communicationDevice else track?.routedDevice
        if (!isBluetooth(out)) {
            micOffTicks = 0
            return
        }
        val input = rec.routedDevice ?: return
        if (isBluetooth(input) || input.type != AudioDeviceInfo.TYPE_BUILTIN_MIC) {
            micCheckArmed = false
            return
        }
        micOffTicks++
        if (micOffTicks >= 2 && System.currentTimeMillis() - lastRestartMs > 5000) {
            micCheckArmed = false
            handler.post { if (running) restartAudio("micro chưa chuyển sang tai nghe") }
        }
    }

    private fun candidateDevices(): List<AudioDeviceInfo> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            am.availableCommunicationDevices
        } else {
            am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO || it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            }
        }
    }

    // ---------------------------------------------------------------- nội bộ

    private fun captureLoop(rec: AudioRecord) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        val buf = ByteArray(CHUNK_BYTES)
        var errors = 0
        while (running) {
            var off = 0
            while (running && off < CHUNK_BYTES) {
                val n = try {
                    rec.read(buf, off, CHUNK_BYTES - off)
                } catch (e: Exception) {
                    AudioRecord.ERROR_DEAD_OBJECT
                }
                if (n > 0) {
                    off += n
                    errors = 0
                } else {
                    // Không có dữ liệu hoặc lỗi: nghỉ một chút (tránh vòng lặp quay tít ăn pin)
                    if (n < 0) Log.w(TAG, "AudioRecord.read lỗi $n")
                    errors++
                    if (n == AudioRecord.ERROR_DEAD_OBJECT || errors > 50) {
                        captureBroken = true
                        return
                    }
                    try { Thread.sleep(20) } catch (e: InterruptedException) { return }
                }
            }
            if (off == CHUNK_BYTES) {
                lastFrameMs = System.currentTimeMillis()
                onMic(buf.copyOf())
            }
        }
    }

    private fun playLoop(trk: AudioTrack) {
        Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
        while (running) {
            val chunk = try {
                playQueue.pollFirst(5, TimeUnit.SECONDS) // stop() đánh thức; bản cũ tự dậy 10 lần mỗi giây
            } catch (e: InterruptedException) {
                null
            } ?: continue
            val n = try { trk.write(chunk, 0, chunk.size) } catch (e: Exception) { AudioTrack.ERROR_DEAD_OBJECT }
            if (n == AudioTrack.ERROR_DEAD_OBJECT) {
                playBroken = true
                return
            }
        }
    }

    /**
     * Chọn tai nghe / loa. Không bao giờ ném lỗi: tai nghe Bluetooth ngắt ĐÚNG LÚC đang chọn thì Android báo
     * "thiết bị không hợp lệ" – trước đây lỗi này xảy ra trong tác vụ hẹn giờ (không ai bắt) → app tắt hẳn.
     */
    private fun selectDevice() {
        try {
            selectDeviceUnsafe()
        } catch (e: Exception) {
            Log.w(TAG, "selectDevice", e)
        }
    }

    @Suppress("DEPRECATION")
    private fun selectDeviceUnsafe() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = am.availableCommunicationDevices
            val current = am.communicationDevice
            val preferred = devices.firstOrNull { it.id == preferredDeviceId }
            val priority = headsetPriority + AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
            val ordered = if (forceSpeaker) {
                devices.filter { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
            } else {
                listOfNotNull(preferred) + priority.mapNotNull { type -> devices.firstOrNull { it.type == type } }
            }
            for (device in ordered) {
                if (current != null && current.id == device.id) return // đã đúng thiết bị
                if (am.setCommunicationDevice(device)) {
                    Log.i(TAG, "Dùng thiết bị: ${describe(device)}")
                    onState("device:${describe(device)}")
                    return
                }
            }
        } else {
            val outputs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            val hasBluetooth = outputs.any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO }
            val hasWired = outputs.any { it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET }
            if (hasBluetooth && !forceSpeaker) {
                // Bản cũ: cờ usedLegacySco còn từ lần nối trước → tai nghe nối lại thì không bật lại SCO,
                // còn loa ngoài đã bật lúc tai nghe ngắt thì vẫn bật (loa ngoài lấn SCO).
                if (usedLegacySco && am.isBluetoothScoOn) return
                if (usedLegacySpeaker) {
                    am.isSpeakerphoneOn = false
                    usedLegacySpeaker = false
                }
                am.startBluetoothSco()
                am.isBluetoothScoOn = true
                usedLegacySco = true
                onState("device:Tai nghe Bluetooth")
            } else {
                if (usedLegacySco) {
                    am.isBluetoothScoOn = false
                    am.stopBluetoothSco()
                    usedLegacySco = false
                }
                if (!hasWired || forceSpeaker) {
                    am.isSpeakerphoneOn = true
                    if (!usedLegacySpeaker) onState("device:Loa ngoài điện thoại")
                    usedLegacySpeaker = true
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun restoreRouting() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                am.clearCommunicationDevice()
            } else {
                if (usedLegacySco) {
                    am.isBluetoothScoOn = false
                    am.stopBluetoothSco()
                }
                if (usedLegacySpeaker) am.isSpeakerphoneOn = false
            }
        } catch (e: Exception) {
            Log.w(TAG, "restoreRouting", e)
        }
        usedLegacySco = false
        usedLegacySpeaker = false
        try { am.mode = AudioManager.MODE_NORMAL } catch (e: Exception) { Log.w(TAG, "mode normal", e) }
    }

    /** Âm thanh đang ra tai nghe (Bluetooth, có dây, USB) chứ không phải loa điện thoại. */
    private fun isHeadset(d: AudioDeviceInfo?): Boolean {
        if (d == null) return false
        if (isBluetooth(d)) return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && d.type == AudioDeviceInfo.TYPE_HEARING_AID) return true
        return d.type == AudioDeviceInfo.TYPE_WIRED_HEADSET || d.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
            d.type == AudioDeviceInfo.TYPE_USB_HEADSET
    }

    private fun isBluetooth(d: AudioDeviceInfo?): Boolean {
        if (d == null) return false
        if (d.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO || d.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
            d.type == AudioDeviceInfo.TYPE_HEARING_AID
        ) return true
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && d.type == AudioDeviceInfo.TYPE_BLE_HEADSET
    }

    private fun describe(d: AudioDeviceInfo?): String? {
        if (d == null) return null
        val kind = when (d.type) {
            AudioDeviceInfo.TYPE_BUILTIN_MIC -> "Micro điện thoại"
            AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Loa ngoài điện thoại"
            AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "Loa thoại điện thoại"
            AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Tai nghe Bluetooth"
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "Tai nghe Bluetooth (nghe nhạc)"
            AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Tai nghe có dây"
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "Tai nghe có dây (không micro)"
            AudioDeviceInfo.TYPE_USB_HEADSET -> "Tai nghe USB"
            else -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && d.type == AudioDeviceInfo.TYPE_BLE_HEADSET) {
                "Tai nghe Bluetooth LE"
            } else {
                "Thiết bị loại ${d.type}"
            }
        }
        val name = d.productName?.toString().orEmpty()
        return if (name.isBlank()) kind else "$kind – $name"
    }
}
