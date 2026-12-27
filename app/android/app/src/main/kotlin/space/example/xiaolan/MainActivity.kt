package space.example.xiaolan

import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    private val updates by lazy { AppUpgrade(this) }
    private val photos by lazy { Photos(this) }
    override fun onNewIntent(intent:android.content.Intent) {
        super.onNewIntent(intent)
        updates.notification(intent)
    }
    override fun onRequestPermissionsResult(code:Int,permissions:Array<out String>,results:IntArray) {
        super.onRequestPermissionsResult(code,permissions,results)
        if(code==81)photos.permissionResult()
    }
    override fun onResume() {
        super.onResume()
        updates.resume()
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "space.example.xiaolan/compress")
            .setMethodCallHandler { call, reply ->
                val path = call.argument<String>("path")
                val limit = call.argument<Int>("limit")
                Thread {
                    val bytes = runCatching { compressScreenshot(requireNotNull(path), requireNotNull(limit)) }.getOrNull()
                    runOnUiThread { reply.success(bytes) }
                }.start()
            }
        photos.attach(MethodChannel(engine.dartExecutor.binaryMessenger,"space.example.xiaolan/photos"))
        updates.attach(MethodChannel(engine.dartExecutor.binaryMessenger, "space.example.xiaolan/upgrades"))
        MethodChannel(engine.dartExecutor.binaryMessenger, "space.example.xiaolan/installation")
            .setMethodCallHandler { call, reply ->
                if (call.method != "device") {
                    reply.notImplemented()
                } else {
                    val id = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                    reply.success(id?.takeIf { it.isNotBlank() }?.let {
                        MessageDigest.getInstance("SHA-256")
                            .digest("xiaolan-useai:$it".toByteArray())
                            .joinToString("") { byte -> "%02x".format(byte) }
                    })
                }
            }
    }
}
