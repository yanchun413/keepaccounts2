package space.example.xiaolan

import android.app.*
import android.content.*
import android.os.*
import android.net.Uri
import android.provider.Settings
import android.content.pm.PackageManager
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.*
import java.net.URL
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection
import kotlin.concurrent.thread

private val Context.prefs get() = getSharedPreferences("downloads", Context.MODE_PRIVATE)
private val Context.apk get() = File(cacheDir, "updates/latest.apk")
@Suppress("DEPRECATION")
private val Context.installed get() = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)

@Suppress("DEPRECATION")
private fun Context.verify(data: JSONObject, file: File = apk) {
    val digest = MessageDigest.getInstance("SHA-256")
    check(file.length()==data.getLong("size"))
    file.inputStream().buffered().use { stream ->
        val buffer=ByteArray(65536)
        while(true) {
            val n=stream.read(buffer)
            if(n<0) break
            digest.update(buffer,0,n)
        }
    }
    check(digest.digest().joinToString(""){"%02x".format(it)}==data.getString("sha256"))
    val info=checkNotNull(packageManager.getPackageArchiveInfo(file.absolutePath,PackageManager.GET_SIGNATURES))
    check(info.packageName==packageName && info.versionCode==data.getInt("build") && info.versionCode>installed.versionCode)
    check(!info.signatures.isNullOrEmpty() && info.signatures.contentEquals(installed.signatures))
}

class UpdateService: Service() {
    companion object {
        @Volatile var running=false
        @Volatile var bytes=0L
        @Volatile var status=""
    }
    private val manager by lazy { getSystemService(NotificationManager::class.java) }
    override fun onBind(intent:Intent?)=null
    private fun notice(label:String, size:Long, done:Boolean=false): Notification {
        val channel="xiaolan_update"
        val builder=if(Build.VERSION.SDK_INT>=26) {
            manager.createNotificationChannel(NotificationChannel(channel,"版本更新",NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this,channel)
        } else Notification.Builder(this)
        val launch=Intent(this,MainActivity::class.java).setAction("xiaolan.UPDATE").addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val tap=PendingIntent.getActivity(this,61,launch,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        builder.setSmallIcon(if(done) android.R.drawable.stat_sys_download_done else android.R.drawable.stat_sys_download)
            .setContentTitle("小蓝记账 · 版本更新").setContentText(label).setOnlyAlertOnce(true)
            .setOngoing(!done).setAutoCancel(done).setContentIntent(tap)
        if(!done) builder.setProgress(100,(100L*bytes/size).toInt(),false)
        return builder.build()
    }
    override fun onStartCommand(intent:Intent?, flags:Int, startId:Int):Int {
        if(running) return START_REDELIVER_INTENT
        val data=JSONObject(prefs.getString("release","{}")!!)
        val size=data.optLong("size")
        if(size !in 1..157286400L){stopSelf();return START_NOT_STICKY}
        val partial=File(cacheDir,"updates/"+data.getString("sha256")+".part")
        partial.parentFile!!.mkdirs()
        bytes=partial.length()
        status="正在连接"
        startForeground(61,notice(status,size))
        running=true
        thread {
            val result=runCatching {
                if(!runCatching { verify(data) }.isSuccess) {
                    if(partial.length()>size) partial.delete()
                    for(attempt in 0..3) {
                        if(partial.length()==size) break
                        try {
                            if(cacheDir.usableSpace < size-partial.length()+1048576) error("手机空间不足，请释放空间后重试")
                            transfer(data.getString("version"),partial,size)
                            break
                        } catch(e:IOException) {
                            if(attempt==3) throw e
                            status="网络中断，正在重试（"+(attempt+1)+"/3）"
                            manager.notify(61,notice(status,size))
                            Thread.sleep(2000L shl attempt)
                        }
                    }
                    status="正在校验安装包"
                    if(!runCatching{verify(data,partial)}.isSuccess) {
                        partial.delete()
                        error("安装包校验未通过，请重新下载")
                    }
                    check(partial.renameTo(apk)){"无法保存安装包，请检查存储空间"}
                }
            }
            val state=if(result.isSuccess) "ready" else "failed"
            val message=when(val ex=result.exceptionOrNull()) {
                null -> "下载完成，点此查看并安装"
                is IllegalStateException -> ex.message?:"安装包无法使用"
                is java.net.SocketTimeoutException -> "下载超时，已保留进度，可继续下载"
                is IOException -> "连接中断或写入失败，请检查网络和存储后继续"
                else -> "下载失败，请稍后继续"
            }
            prefs.edit().putString("state",state).putString("message",message).commit()
            Handler(Looper.getMainLooper()).post {
                running=false
                stopForeground(STOP_FOREGROUND_REMOVE)
                manager.notify(62,notice(message,size,true))
                stopSelf()
            }
        }
        return START_REDELIVER_INTENT
    }
    private fun transfer(name:String,file:File,size:Long) {
        val start=file.length()
        val connection=URL("https://keepaccounts2.example.com/download/xiaolan-$name.apk").openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects=false
            connection.connectTimeout=20000
            connection.readTimeout=60000
            connection.setRequestProperty("Accept-Encoding","identity")
            if(start>0)connection.setRequestProperty("Range","bytes=$start-")
            val resume=connection.responseCode==206
            if(resume) {
                if(connection.getHeaderField("Content-Range")!="bytes $start-"+(size-1)+"/$size") throw IOException()
            } else if(connection.responseCode!=200) throw IOException()
            bytes=if(resume) start else 0
            if(connection.contentLengthLong>=0 && connection.contentLengthLong!=size-bytes) throw IOException()
            connection.inputStream.use { input ->
                FileOutputStream(file,resume).buffered().use { out ->
                    val buf=ByteArray(65536)
                    var last=0L
                    while(true) {
                        val n=input.read(buf)
                        if(n<0)break
                        if(bytes+n>size)throw IOException()
                        out.write(buf,0,n)
                        bytes+=n
                        status="正在下载"
                        val now=SystemClock.elapsedRealtime()
                        if(now-last>800 || bytes==size) {
                            last=now
                            manager.notify(61,notice("%.1f / %.1f MB · %d%%".format(bytes/1048576.0,size/1048576.0,100*bytes/size),size))
                        }
                    }
                }
            }
            if(bytes!=size)throw IOException()
        } finally { connection.disconnect() }
    }
}

@Suppress("DEPRECATION")
class AppUpgrade(private val host: Activity) {
    private var pending:JSONObject?=null
    private var channel:MethodChannel?=null
    fun notification(intent:Intent?) {
        if(intent?.action=="xiaolan.UPDATE") {
            channel?.invokeMethod("openUpdate",null)
            intent.action=null
        }
    }
    fun attach(bridge:MethodChannel) {
        channel=bridge
        bridge.setMethodCallHandler { call,reply ->
            val prefs=host.prefs
            when(call.method) {
                "version"-> reply.success(mapOf("build" to host.installed.versionCode,"name" to host.installed.versionName))
                "saved"-> {
                    val open=host.intent.action=="xiaolan.UPDATE"
                    if(open) host.intent.action=null
                    reply.success(mapOf("release" to prefs.getString("release",null),"open" to open))
                }
                "progress"->reply.success(mapOf("bytes" to UpdateService.bytes,
                    "state" to (if(UpdateService.running) "active" else prefs.getString("state","failed")),
                    "message" to (if(UpdateService.running) UpdateService.status else prefs.getString("message","下载已暂停，请继续"))))
                "download","install"-> {
                    val data=JSONObject(call.arguments as Map<*,*>)
                    if(!data.optString("version").matches(Regex("[0-9]+[.][0-9]+[.][0-9]+")) ||
                       !data.optString("sha256").matches(Regex("[a-f0-9]{64}")) ||
                       data.optInt("size") !in 1..157286400 || data.optInt("build")<=host.installed.versionCode) {
                        reply.error("invalid","请重新检查版本",null)
                    } else if(call.method=="install") install(data,reply)
                    else runCatching {
                        if(!UpdateService.running) {
                            if(Build.VERSION.SDK_INT>=33 && host.checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=0)
                                host.requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"),61)
                            prefs.edit().putString("release",data.toString()).putString("state","starting").commit()
                            val intent=Intent(host,UpdateService::class.java)
                            if(Build.VERSION.SDK_INT>=26)host.startForegroundService(intent) else host.startService(intent)
                        }
                        reply.success("active")
                    }.onFailure { reply.error("service","请允许小蓝记账在后台下载后重试",null) }
                }
                else->reply.notImplemented()
            }
        }
    }
    private fun install(data:JSONObject,reply:MethodChannel.Result?) {
        thread {
            val valid=runCatching{host.verify(data)}.isSuccess
            host.runOnUiThread {
                runCatching {
                    check(valid)
                    if(Build.VERSION.SDK_INT>=26 && !host.packageManager.canRequestPackageInstalls()) {
                        pending=data
                        host.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+host.packageName)))
                    } else {
                        val uri=FileProvider.getUriForFile(host,host.packageName+".updates",host.apk)
                        host.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri,"application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                    }
                    reply?.success(null)
                }.onFailure {reply?.error("install","请检查安装权限或重新下载",null)}
            }
        }
    }
    fun resume() {
        val data=pending?:return
        pending=null
        if(Build.VERSION.SDK_INT>=26 && host.packageManager.canRequestPackageInstalls())install(data,null)
    }
}
