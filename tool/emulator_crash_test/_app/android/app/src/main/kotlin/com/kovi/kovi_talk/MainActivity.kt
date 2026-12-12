package com.kovi.kovi_talk

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache

/**
 * Màn hình của app. Chỉ "gắn" vào bộ máy Flutter đang chạy sẵn trong KoviApp:
 * đóng màn hình (Back, Home, vuốt khỏi đa nhiệm) không làm dừng phiên dịch.
 */
class MainActivity : FlutterActivity() {

    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get(KoviApp.ENGINE_ID)

    /** Không hủy bộ máy Flutter khi màn hình đóng – phiên dịch tiếp tục chạy nền. */
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        KoviApp.instance.attachActivity(this)
    }

    override fun onResume() {
        super.onResume()
        KoviApp.instance.attachActivity(this)
    }

    override fun onDestroy() {
        KoviApp.instance.detachActivity(this)
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        KoviApp.instance.onPermissionsResult(requestCode)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        KoviApp.instance.onFileResult(requestCode, resultCode, data)
    }
}
