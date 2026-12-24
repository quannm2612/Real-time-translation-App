package com.kovi.kovi_talk

import android.annotation.SuppressLint
import android.content.Context
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.SoftApConfiguration
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Nối hai máy bằng Wi-Fi, không dùng Bluetooth (để không tranh sóng với tai nghe).
 *
 * Máy chủ: bật điểm phát Wi-Fi nội bộ (LocalOnlyHotspot) – tên mạng/mật khẩu ngẫu nhiên mỗi phiên,
 *          không chia sẻ internet. Internet của máy chủ vẫn đi qua dữ liệu di động.
 * Máy khách (Android 10+): xin vào đúng mạng đó (WifiNetworkSpecifier). Android hiện hộp thoại
 *          xác nhận; sau khi vào, toàn bộ kết nối của app đi qua mạng này (bindProcessToNetwork).
 *
 * Sự kiện gửi về Flutter qua [onEvent]:
 *   {type: hotspot, state: stopped|failed, message}
 *   {type: wifi, state: available|lost|unavailable, gateway}
 */
class WifiLink(context: Context, private val onEvent: (Map<String, Any?>) -> Unit) {
    companion object {
        private const val TAG = "KoviWifi"
    }

    private val appContext = context.applicationContext
    private val wifi = appContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
    private val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val handler = Handler(Looper.getMainLooper())
    private var reservation: WifiManager.LocalOnlyHotspotReservation? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    /**
     * Mỗi lần bật điểm phát có một mã riêng. Sự kiện của lần bật CŨ (onStopped/onStarted đến muộn) bị bỏ qua:
     * trước đây onStopped của lần cũ xóa mất reservation của lần mới (điểm phát không tắt được khi kết thúc)
     * và làm app bật lại điểm phát đang chạy tốt (đổi tên mạng → máy khách mất kết nối).
     */
    private var hotspotGeneration = 0

    /** Chạy phần xử lý sự kiện của Android: lỗi bất ngờ trong callback chỉ ghi lại, không làm tắt app. */
    private inline fun safely(what: String, block: () -> Unit) {
        try {
            block()
        } catch (e: Exception) {
            Log.w(TAG, what, e)
        }
    }

    // ---------------------------------------------------------------- máy chủ

    @SuppressLint("MissingPermission")
    fun startHotspot(result: MethodChannel.Result) {
        stopHotspot()
        val generation = ++hotspotGeneration
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && Build.VERSION.SDK_INT <= Build.VERSION_CODES.S_V2) {
            val lm = appContext.getSystemService(Context.LOCATION_SERVICE) as LocationManager
            if (!lm.isLocationEnabled) {
                result.error("location_off", "Hãy bật Vị trí (GPS) rồi thử lại – Android cần Vị trí để bật điểm phát Wi-Fi.", null)
                return
            }
        }
        var replied = false
        fun reply(block: () -> Unit) {
            if (!replied) {
                replied = true
                block()
            }
        }
        // Có máy không bao giờ gọi lại (không onStarted, không onFailed) → app kẹt mãi ở "Đang bật điểm phát"
        handler.postDelayed({
            reply { result.error("hotspot_failed", "Android không bật điểm phát sau 20 giây – thử lại, hoặc tắt/bật Wi-Fi.", null) }
        }, 20000)
        try {
            wifi.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(res: WifiManager.LocalOnlyHotspotReservation) {
                    if (generation != hotspotGeneration) {
                        // Đã có lệnh tắt / bật lần mới trong lúc chờ → trả lại điểm phát thừa này
                        try { res.close() } catch (e: Exception) { Log.w(TAG, "close stale", e) }
                        reply { result.error("hotspot_failed", "Điểm phát đã được bật lại lần khác", null) }
                        return
                    }
                    reservation = res
                    val info = try {
                        describe(res)
                    } catch (e: Exception) {
                        reply { result.error("hotspot_failed", "Không đọc được tên/mật khẩu điểm phát: ${e.message}", null) }
                        return
                    }
                    info["sta_ap_concurrency"] = staApConcurrency()
                    waitForHotspotIp(15) { ip ->
                        if (generation != hotspotGeneration) {
                            // Tắt / bật lần mới trong lúc chờ IP (DE_XUAT_SUA_LOI_V523 mục 2.7): không báo điểm phát đã đóng
                            reply { result.error("hotspot_failed", "Điểm phát đã bị tắt trong lúc chờ địa chỉ IP", null) }
                            return@waitForHotspotIp
                        }
                        info["ip"] = ip
                        Log.i(TAG, "Điểm phát: ${info["ssid"]} ip=$ip")
                        reply { result.success(info) }
                    }
                }

                override fun onStopped() {
                    if (generation != hotspotGeneration) return
                    reservation = null
                    reply { result.error("hotspot_failed", "Điểm phát Wi-Fi bị tắt ngay khi vừa bật", null) }
                    onEvent(mapOf("type" to "hotspot", "state" to "stopped", "message" to "Điểm phát Wi-Fi đã tắt"))
                }

                override fun onFailed(reason: Int) {
                    val message = failureText(reason)
                    reply { result.error("hotspot_failed", message, reason) }
                    if (generation != hotspotGeneration) return
                    onEvent(mapOf("type" to "hotspot", "state" to "failed", "message" to message))
                }
            }, handler)
        } catch (e: Exception) {
            reply { result.error("hotspot_failed", "Không bật được điểm phát Wi-Fi: ${e.message}", null) }
        }
    }

    fun stopHotspot() {
        hotspotGeneration++ // mọi sự kiện của lần bật trước đều bị bỏ qua
        try {
            reservation?.close()
        } catch (e: Exception) {
            Log.w(TAG, "close reservation", e)
        }
        reservation = null
    }

    @Suppress("DEPRECATION")
    private fun describe(res: WifiManager.LocalOnlyHotspotReservation): MutableMap<String, Any?> {
        val m = mutableMapOf<String, Any?>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val c = res.softApConfiguration
            m["ssid"] = c.ssid
            m["passphrase"] = c.passphrase
            m["security"] = when (c.securityType) {
                SoftApConfiguration.SECURITY_TYPE_OPEN -> "open"
                SoftApConfiguration.SECURITY_TYPE_WPA3_SAE -> "wpa3"
                else -> "wpa2" // WPA2 hoặc WPA3 chế độ chuyển tiếp: máy khách dùng WPA2 được
            }
        } else {
            val c = res.wifiConfiguration
            m["ssid"] = c?.SSID?.trim('"')
            m["passphrase"] = c?.preSharedKey?.trim('"')
            m["security"] = if (c?.preSharedKey.isNullOrEmpty()) "open" else "wpa2"
        }
        return m
    }

    /** Máy có chạy được Wi-Fi thường + điểm phát cùng lúc không (null = Android cũ, không rõ). */
    private fun staApConcurrency(): Boolean? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try { wifi.isStaApConcurrencySupported } catch (e: Exception) { null }
        } else {
            null
        }

    private fun failureText(reason: Int): String = when (reason) {
        WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE ->
            "Đang bật Điểm phát di động hoặc chế độ Wi-Fi khác – hãy tắt Điểm phát di động rồi thử lại."
        WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED ->
            "Máy không cho phép bật điểm phát (bị nhà mạng hoặc quản trị chặn)."
        WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL ->
            "Không tìm được kênh Wi-Fi trống – thử tắt rồi bật lại Wi-Fi."
        else -> "Không bật được điểm phát Wi-Fi (mã lỗi $reason)."
    }

    /** Địa chỉ IP của máy chủ trên điểm phát (thường có dạng x.x.x.1). Thử nhiều lần vì cần chút thời gian. */
    private fun waitForHotspotIp(triesLeft: Int, done: (String?) -> Unit) {
        val ip = findHotspotIp()
        if (ip != null || triesLeft <= 0) {
            done(ip)
            return
        }
        handler.postDelayed({ waitForHotspotIp(triesLeft - 1, done) }, 200)
    }

    @Suppress("DEPRECATION")
    private fun stationInterfaces(): Set<String> {
        val names = mutableSetOf<String>()
        for (n in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(n) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                cm.getLinkProperties(n)?.interfaceName?.let { names.add(it) }
            }
        }
        return names
    }

    private fun findHotspotIp(): String? {
        val exclude = stationInterfaces()
        val ifaces = try {
            NetworkInterface.getNetworkInterfaces()?.toList() ?: return null
        } catch (e: Exception) {
            return null
        }
        var best: String? = null
        var bestScore = -1
        for (n in ifaces) {
            val name = n.name.lowercase()
            if (!n.isUp || n.isLoopback || name in exclude) continue
            val nameScore = when {
                name.startsWith("ap") || name.startsWith("swlan") || name.startsWith("softap") -> 2
                name.startsWith("wlan") -> 1
                else -> -1
            }
            if (nameScore < 0) continue
            for (a in n.inetAddresses.toList()) {
                if (a !is Inet4Address || a.isLoopbackAddress || !a.isSiteLocalAddress) continue
                val ip = a.hostAddress ?: continue
                val score = nameScore * 2 + if (ip.endsWith(".1")) 1 else 0
                if (score > bestScore) {
                    best = ip
                    bestScore = score
                }
            }
        }
        return best
    }

    // ---------------------------------------------------------------- internet (máy chủ)

    private var internetCallback: ConnectivityManager.NetworkCallback? = null

    /** Trạng thái internet đã báo gần nhất (null = chưa báo) – chỉ báo khi ĐỔI trạng thái. */
    private var internetState: Boolean? = null
    private var internetNetwork: Network? = null

    /** Mạng mặc định đã có internet gần nhất (để nhận ra lúc đổi Wi-Fi ↔ 4G). */
    private var validatedNetwork: Network? = null
    private var validatedTransport: String = "other"

    private fun transportName(caps: NetworkCapabilities): String = when {
        caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
        caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
        else -> "other"
    }

    private fun reportInternet(ok: Boolean) {
        if (internetState == ok) return
        internetState = ok
        onEvent(mapOf("type" to "internet", "state" to if (ok) "available" else "lost"))
    }

    /**
     * Báo khi máy mất / có lại internet: {type: internet, state: available|lost}.
     * Trước đây onCapabilitiesChanged (đổi cường độ sóng 4G…) bắn "available" liên tục, và mạng còn nối
     * nhưng mất internet thật (VALIDATED mất) thì không báo gì.
     */
    fun watchInternet() {
        if (internetCallback != null) {
            // Phiên mới mà vẫn đang theo dõi từ phiên trước: báo lại mạng hiện tại để phiên mới biết điểm xuất phát
            val net = validatedNetwork
            if (net != null) {
                onEvent(mapOf("type" to "network", "transport" to validatedTransport, "id" to net.toString()))
            }
            return
        }
        internetState = null
        validatedNetwork = null
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                internetNetwork = network
            }

            override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = safely("internet caps") {
                internetNetwork = network
                val validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                reportInternet(validated)
                // Mạng mặc định đổi sang mạng khác đã dùng được (vào / ra Wi-Fi): báo để app chuyển kết nối
                // Soniox sang mạng mới trước khi Android cắt kết nối của mạng cũ.
                if (validated && network != validatedNetwork) {
                    validatedNetwork = network
                    validatedTransport = transportName(caps)
                    onEvent(mapOf("type" to "network", "transport" to validatedTransport, "id" to network.toString()))
                }
            }

            override fun onLost(network: Network) {
                if (internetNetwork != null && internetNetwork != network) return // mạng cũ, đã có mạng mới
                internetNetwork = null
                // Chờ chút: thường Android chuyển ngay sang mạng khác (Wi-Fi → 4G), tránh báo mất giả
                handler.postDelayed({
                    if (internetCallback != null && internetNetwork == null) reportInternet(false)
                }, 1500)
            }
        }
        internetCallback = callback
        try {
            cm.registerDefaultNetworkCallback(callback, handler)
        } catch (e: Exception) {
            Log.w(TAG, "registerDefaultNetworkCallback", e)
            internetCallback = null
            return
        }
        // Không có mạng mặc định nào thì Android không gọi callback → tự báo "mất" sau 3 giây
        handler.postDelayed({
            if (internetCallback != null && internetState == null) safely("internet first") {
                val active = cm.activeNetwork
                val caps = active?.let { cm.getNetworkCapabilities(it) }
                reportInternet(caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true)
            }
        }, 3000)
    }

    /**
     * App thấy mạng mặc định không vào được internet (Soniox nối mãi không được) trong khi Android vẫn tưởng có:
     * báo để Android kiểm tra lại ngay. Kiểm tra hỏng → Android bỏ "có internet" của mạng đó và chuyển sang 4G
     * (thay vì chờ tới cả phút mới tự phát hiện). Trả về false nếu không có mạng nào.
     */
    fun reportBadNetwork(): Boolean {
        val n = cm.activeNetwork ?: return false
        return try {
            cm.reportNetworkConnectivity(n, false)
            Log.i(TAG, "Báo Android: mạng $n không vào được internet")
            true
        } catch (e: Exception) {
            Log.w(TAG, "reportNetworkConnectivity", e)
            false
        }
    }

    fun stopInternetWatch() {
        val callback = internetCallback ?: return
        internetCallback = null
        internetNetwork = null
        internetState = null
        validatedNetwork = null
        try {
            cm.unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            Log.w(TAG, "unregister internet", e)
        }
    }

    /**
     * Máy đang nối một Wi-Fi khác có internet? (Wi-Fi nhà, quán…) Samsung "Wi-Fi thông minh" có thể
     * tự kéo máy về mạng đó sau vài giây vì Wi-Fi của máy chủ không có internet → mất kết nối.
     */
    @Suppress("DEPRECATION")
    fun otherWifiWithInternet(): Boolean {
        for (n in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(n) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            ) return true
        }
        return false
    }

    // ---------------------------------------------------------------- chế độ "Điểm phát di động"
    //
    // Máy chủ bật Điểm phát di động bình thường của Samsung (tên/mật khẩu cố định, có chia sẻ internet).
    // App không bật/tắt được điểm phát này (Android không cho) – chỉ dò IP của nó.
    // Máy khách lưu mạng đó như Wi-Fi thường (một lần) → Android tự nối lại khi ở gần, không cần app xin vào.

    /** IP của máy chủ trên Điểm phát di động đang bật (null = chưa bật điểm phát). */
    fun tetherIp(): String? = findHotspotIp()

    private var wifiWatchCallback: ConnectivityManager.NetworkCallback? = null
    private var boundWifi: Network? = null

    /**
     * Máy khách rớt khỏi Wi-Fi: nhờ Android dò lại ngay rồi mỗi 35 giây (Android chỉ cho 4 lần / 2 phút).
     * Máy thật 29/11 (Galaxy Tab S10+, tắt màn hình): rớt khỏi điểm phát rồi 3–7 phút sau mới tự vào lại, vì lúc
     * tắt màn hình Android dò Wi-Fi rất thưa; mở màn hình lên là vào lại ngay. Kết quả dò mới làm Android tự nối
     * lại mạng đã lưu (điểm phát của máy chủ) sớm hơn.
     */
    private val scanNudge = object : Runnable {
        override fun run() {
            if (!needScan()) return
            try {
                @Suppress("DEPRECATION")
                val ok = wifi.startScan()
                Log.i(TAG, "Chưa thấy máy chủ → nhờ Android dò lại: $ok")
            } catch (e: Exception) {
                Log.w(TAG, "startScan", e)
            }
            handler.removeCallbacks(scanReport)
            handler.postDelayed(scanReport, 6000)
            handler.postDelayed(this, 35000)
        }
    }

    /** Tên điểm phát của máy chủ (để tìm trong kết quả dò). */
    private var watchedSsid: String? = null

    /** Máy khách đang ở trong một Wi-Fi nhưng không thấy máy chủ (vào nhầm mạng): vẫn tiếp tục dò điểm phát. */
    private var searching = false

    private fun needScan() = wifiWatchCallback != null && (boundWifi == null || searching)

    fun setSearching(on: Boolean) {
        if (wifiWatchCallback == null || searching == on) return
        searching = on
        if (on) {
            handler.removeCallbacks(scanNudge)
            handler.post(scanNudge)
        } else if (boundWifi != null) {
            stopScanning()
        }
    }

    private fun stopScanning() {
        handler.removeCallbacks(scanNudge)
        handler.removeCallbacks(scanReport)
    }

    /**
     * Báo kết quả dò: điểm phát có trong không khí mà Android không vào, hay không thấy điểm phát. Hai trường hợp
     * có cách sửa khác hẳn nhau. Android giấu kết quả khi thiếu quyền / tắt Vị trí / app chạy nền → báo rõ lý do,
     * không nói nhầm là "không thấy".
     */
    private val scanReport = Runnable {
        if (!needScan()) return@Runnable
        safely("scan report") { onEvent(scanResult()) }
    }

    @Suppress("DEPRECATION")
    private fun scanResult(): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        out["type"] = "wifi_scan"
        out["on_wifi"] = boundWifi != null
        val lm = appContext.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && !lm.isLocationEnabled) {
            out["reason"] = "location_off"
            return out
        }
        if (appContext.checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            out["reason"] = "no_permission"
            return out
        }
        val results = try {
            wifi.scanResults
        } catch (e: SecurityException) {
            out["reason"] = "no_permission"
            return out
        }
        if (results.isNullOrEmpty()) {
            out["reason"] = "empty"
            return out
        }
        val nowUs = android.os.SystemClock.elapsedRealtimeNanos() / 1000
        // Chỉ tính mạng thấy trong 30 giây gần đây; danh sách cũ hơn nghĩa là Android chưa chịu dò lại
        val fresh = results.filter { nowUs - it.timestamp < 30_000_000L }
        if (fresh.isEmpty()) {
            out["reason"] = "stale"
            out["age_s"] = (nowUs - results.maxOf { it.timestamp }) / 1_000_000L
            return out
        }
        out["total"] = fresh.size
        val host = fresh.filter { it.SSID == watchedSsid }.maxByOrNull { it.level }
        out["found"] = host != null
        if (host != null) {
            out["rssi"] = host.level
            out["freq"] = host.frequency
        }
        return out
    }

    /**
     * Máy khách: theo dõi mạng Wi-Fi máy đang nối (do Android tự nối). Có Wi-Fi → gắn kết nối của app vào
     * mạng đó (để vẫn nói chuyện được với máy chủ kể cả khi Android chọn 4G làm mạng chính) và báo
     * {type: wifi, state: available, gateway}; mất → {state: lost}. Wi-Fi đang tắt → {state: wifi_off}.
     */
    fun watchWifi(ssid: String? = null) {
        stopWifiWatch()
        watchedSsid = ssid
        if (!wifi.isWifiEnabled) {
            onEvent(mapOf("type" to "wifi", "state" to "wifi_off", "message" to "Hãy bật Wi-Fi trên máy này"))
        }
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            private fun current() = wifiWatchCallback === this

            override fun onAvailable(network: Network) {
                if (!current()) return
                // Đang ở trong điểm phát do app xin vào: bỏ qua Wi-Fi khác (máy nối được hai Wi-Fi cùng lúc)
                if (hostNetwork != null && network != hostNetwork) return
                boundWifi = network
                searching = false // mạng mới: phần Dart thử máy chủ trước, không thấy thì bật dò lại
                stopScanning()
                try { cm.bindProcessToNetwork(network) } catch (e: Exception) { Log.w(TAG, "bind", e) }
                safely("wifi available") {
                    onEvent(mapOf("type" to "wifi", "state" to "available", "gateway" to gatewayOf(cm.getLinkProperties(network))))
                }
            }

            override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                if (!current() || network != boundWifi) return
                safely("wifi link") {
                    onEvent(mapOf("type" to "wifi", "state" to "available", "gateway" to gatewayOf(linkProperties)))
                }
            }

            override fun onLost(network: Network) {
                if (!current() || network != boundWifi) return
                boundWifi = null
                try { cm.bindProcessToNetwork(null) } catch (e: Exception) { Log.w(TAG, "unbind", e) }
                searching = false
                onEvent(mapOf("type" to "wifi", "state" to "lost"))
                stopScanning()
                handler.postDelayed(scanNudge, 4000)
            }
        }
        wifiWatchCallback = callback
        try {
            cm.registerNetworkCallback(request, callback, handler)
        } catch (e: Exception) {
            Log.w(TAG, "registerNetworkCallback", e)
            wifiWatchCallback = null
        }
    }

    fun stopWifiWatch() {
        stopScanning()
        searching = false
        val callback = wifiWatchCallback ?: return
        wifiWatchCallback = null
        try { cm.unregisterNetworkCallback(callback) } catch (e: Exception) { Log.w(TAG, "unregister wifi watch", e) }
        if (boundWifi != null) {
            boundWifi = null
            try { cm.bindProcessToNetwork(null) } catch (e: Exception) { Log.w(TAG, "unbind", e) }
        }
    }

    /**
     * Hộp thoại "Lưu mạng Wi-Fi này?" của Android 11+ (ACTION_WIFI_ADD_NETWORKS): mạng được lưu như khi tự
     * nhập trong Cài đặt Wi-Fi, Android tự nối lại mãi về sau. Trả về null nếu Android quá cũ.
     */
    fun saveNetworkIntent(ssid: String, passphrase: String?, security: String): android.content.Intent? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val b = android.net.wifi.WifiNetworkSuggestion.Builder().setSsid(ssid)
        if (!passphrase.isNullOrEmpty() && security != "open") {
            if (security == "wpa3") b.setWpa3Passphrase(passphrase) else b.setWpa2Passphrase(passphrase)
        }
        return android.content.Intent(android.provider.Settings.ACTION_WIFI_ADD_NETWORKS).putParcelableArrayListExtra(
            android.provider.Settings.EXTRA_WIFI_NETWORK_LIST,
            arrayListOf(b.build()),
        )
    }

    // ---------------------------------------------------------------- máy khách

    // ---- "Nối lại": xin Android chuyển sang điểm phát của máy chủ (5.36)

    private var hostRequest: ConnectivityManager.NetworkCallback? = null
    private var hostNetwork: Network? = null

    /**
     * Chế độ Điểm phát di động, máy đang ở Wi-Fi khác hoặc chưa có Wi-Fi: xin vào thẳng điểm phát của máy chủ.
     * Mạng đã lưu thì Android cũng KHÔNG tự rời một Wi-Fi đang có internet (nhật ký 23/12: 3 lần, tới 58 giây).
     * Lần đầu Android hỏi "Kết nối"; đã đồng ý thì những lần sau với cùng điểm phát không hỏi nữa.
     * Vẫn giữ [watchWifi] chạy song song. Kết quả: {type: host_join, state: joined | unavailable}.
     */
    fun joinHost(ssid: String, passphrase: String?, security: String): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return false
        if (!wifi.isWifiEnabled) {
            onEvent(mapOf("type" to "wifi", "state" to "wifi_off", "message" to "Hãy bật Wi-Fi trên máy này"))
            return false
        }
        releaseHost()
        val callback = object : ConnectivityManager.NetworkCallback() {
            private fun current() = hostRequest === this

            override fun onAvailable(network: Network) {
                if (!current()) return
                hostNetwork = network
                boundWifi = network
                searching = false
                stopScanning()
                try { cm.bindProcessToNetwork(network) } catch (e: Exception) { Log.w(TAG, "bind host", e) }
                safely("host available") {
                    onEvent(mapOf("type" to "host_join", "state" to "joined"))
                    onEvent(mapOf("type" to "wifi", "state" to "available", "gateway" to gatewayOf(cm.getLinkProperties(network))))
                }
            }

            override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                if (!current() || network != hostNetwork) return
                safely("host link") {
                    onEvent(mapOf("type" to "wifi", "state" to "available", "gateway" to gatewayOf(linkProperties)))
                }
            }

            override fun onLost(network: Network) {
                if (!current() || network != hostNetwork) return
                val reported = boundWifi != network // phần theo dõi đã báo "lost" rồi
                boundWifi = null
                releaseHost() // còn giữ yêu cầu thì Android không tự nối lại mạng đã lưu
                try { cm.bindProcessToNetwork(null) } catch (e: Exception) { Log.w(TAG, "unbind host", e) }
                if (!reported) onEvent(mapOf("type" to "wifi", "state" to "lost"))
                // Theo dõi lại từ đầu: máy có thể đang ở sẵn một Wi-Fi khác đã bị bỏ qua ở trên
                if (wifiWatchCallback != null) {
                    watchWifi(watchedSsid)
                    handler.postDelayed(scanNudge, 4000)
                }
            }

            override fun onUnavailable() {
                if (!current()) return
                releaseHost()
                onEvent(mapOf("type" to "host_join", "state" to "unavailable"))
            }
        }
        hostRequest = callback
        return try {
            cm.requestNetwork(hostSpecifier(ssid, passphrase, security), callback, handler, 45000)
            true
        } catch (e: Exception) {
            Log.w(TAG, "requestNetwork host", e)
            hostRequest = null
            false
        }
    }

    /** Hai máy đã tự nối được trong lúc còn chờ: thôi xin (đóng hộp thoại), không rời mạng đang dùng. */
    fun cancelJoinHost() {
        if (hostRequest != null && hostNetwork == null) releaseHost()
    }

    private fun releaseHost() {
        val callback = hostRequest
        hostRequest = null
        hostNetwork = null
        if (callback == null) return
        try { cm.unregisterNetworkCallback(callback) } catch (e: Exception) { Log.w(TAG, "release host", e) }
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.Q)
    private fun hostSpecifier(ssid: String, passphrase: String?, security: String): NetworkRequest {
        val builder = WifiNetworkSpecifier.Builder().setSsid(ssid)
        if (!passphrase.isNullOrEmpty() && security != "open") {
            if (security == "wpa3") builder.setWpa3Passphrase(passphrase) else builder.setWpa2Passphrase(passphrase)
        }
        return NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(builder.build())
            .build()
    }

    fun join(ssid: String, passphrase: String?, security: String) {
        leave()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            onEvent(mapOf("type" to "wifi", "state" to "unavailable", "message" to "Máy khách cần Android 10 trở lên"))
            return
        }
        if (!wifi.isWifiEnabled) {
            onEvent(mapOf("type" to "wifi", "state" to "wifi_off", "message" to "Hãy bật Wi-Fi trên máy này"))
        }
        val request = hostSpecifier(ssid, passphrase, security)
        // Callback chạy trên luồng chính (handler); callback của lệnh cũ (đã leave) thì bỏ qua
        val callback = object : ConnectivityManager.NetworkCallback() {
            private fun current() = networkCallback === this

            override fun onAvailable(network: Network) {
                if (!current()) return
                try { cm.bindProcessToNetwork(network) } catch (e: Exception) { Log.w(TAG, "bind", e) }
                safely("join available") {
                    onEvent(mapOf("type" to "wifi", "state" to "available", "gateway" to gatewayOf(cm.getLinkProperties(network))))
                }
            }

            override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
                if (!current()) return
                safely("join link") {
                    onEvent(mapOf("type" to "wifi", "state" to "available", "gateway" to gatewayOf(linkProperties)))
                }
            }

            override fun onLost(network: Network) {
                if (!current()) return
                try { cm.bindProcessToNetwork(null) } catch (e: Exception) { Log.w(TAG, "unbind", e) }
                onEvent(mapOf("type" to "wifi", "state" to "lost"))
            }

            override fun onUnavailable() {
                if (!current()) return
                onEvent(mapOf("type" to "wifi", "state" to "unavailable", "message" to "Chưa vào được Wi-Fi của máy chủ"))
            }
        }
        networkCallback = callback
        try {
            cm.requestNetwork(request, callback, handler)
        } catch (e: Exception) {
            // Ví dụ: app đã giữ quá nhiều yêu cầu mạng (TooManyRequestsException)
            Log.w(TAG, "requestNetwork", e)
            networkCallback = null
            onEvent(mapOf("type" to "wifi", "state" to "unavailable", "message" to "Không xin vào được Wi-Fi: ${e.message}"))
        }
    }

    fun leave() {
        releaseHost()
        val callback = networkCallback ?: return
        networkCallback = null
        try {
            cm.unregisterNetworkCallback(callback)
        } catch (e: Exception) {
            Log.w(TAG, "unregisterNetworkCallback", e)
        }
        try { cm.bindProcessToNetwork(null) } catch (e: Exception) { Log.w(TAG, "unbind", e) }
    }

    /** Máy khách đang có yêu cầu vào Wi-Fi của máy chủ (dù chưa vào được). */
    val joining: Boolean get() = networkCallback != null

    private fun gatewayOf(lp: LinkProperties?): String? {
        if (lp == null) return null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            lp.dhcpServerAddress?.hostAddress?.let { return it }
        }
        for (route in lp.routes) {
            val g = route.gateway
            if (g is Inet4Address && !g.isAnyLocalAddress) return g.hostAddress
        }
        return null
    }
}
