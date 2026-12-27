package space.example.xiaolan

import android.app.Activity
import android.content.ContentUris
import android.graphics.BitmapFactory
import android.graphics.Bitmap
import android.os.Build
import android.provider.MediaStore.Images.Media
import io.flutter.plugin.common.MethodChannel
import java.io.*
import java.util.concurrent.Executors

class Photos(private val host:Activity) {
    private val pool=Executors.newFixedThreadPool(2)
    private var pending:MethodChannel.Result?=null
    private val permissions get()=when {
        Build.VERSION.SDK_INT>=34 -> arrayOf("android.permission.READ_MEDIA_IMAGES","android.permission.READ_MEDIA_VISUAL_USER_SELECTED")
        Build.VERSION.SDK_INT>=33 -> arrayOf("android.permission.READ_MEDIA_IMAGES")
        else -> arrayOf("android.permission.READ_EXTERNAL_STORAGE")
    }
    fun permissionResult() {
        pending?.success(permissions.any { host.checkSelfPermission(it)==0 })
        pending=null
    }
    fun attach(channel:MethodChannel) {
        channel.setMethodCallHandler { call,reply ->
            if(call.method=="permission") {
                pending=reply
                if(call.arguments!=true && permissions.any{host.checkSelfPermission(it)==0}) permissionResult()
                else host.requestPermissions(permissions,81)
            } else if(call.method=="settings") {
                host.startActivity(android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,android.net.Uri.parse("package:"+host.packageName)))
                reply.success(null)
            } else pool.execute {
                val result=runCatching {
                    val resolver=host.contentResolver
                    val uri=Media.EXTERNAL_CONTENT_URI
                    if(call.method=="list") {
                        val rows=mutableListOf<Map<String,Any>>()
                        resolver.query(uri,arrayOf(Media._ID,Media.BUCKET_DISPLAY_NAME,Media.SIZE),
                            "mime_type IN ('image/jpeg','image/png','image/webp','image/heic','image/heif') AND _size>0",null,"date_added DESC, _id DESC")?.use { c ->
                            while(c.moveToNext())rows.add(mapOf("id" to c.getLong(0),"album" to (c.getString(1)?:"相册"),"size" to c.getLong(2)))
                        }
                        rows
                    } else {
                        val id=call.argument<Number>("id")!!.toLong()
                        val item=ContentUris.withAppendedId(uri,id)
                        if(call.method=="thumb") {
                            val bmp=if(Build.VERSION.SDK_INT>=29) {
                                resolver.loadThumbnail(item,android.util.Size(480,480),null)
                            } else {
                                val file=File.createTempFile("photo-",".tmp",host.cacheDir)
                                try {
                                    resolver.openInputStream(item)!!.use { input ->file.outputStream().use {input.copyTo(it)} }
                                    val bounds=BitmapFactory.Options().apply { inJustDecodeBounds=true }
                                    BitmapFactory.decodeFile(file.path,bounds)
                                    var sample=1
                                    while(bounds.outWidth/sample>768 || bounds.outHeight/sample>768) sample*=2
                                    var decoded=requireNotNull(BitmapFactory.decodeFile(file.path,BitmapFactory.Options().apply { inSampleSize=sample }))
                                    val side=maxOf(decoded.width,decoded.height)
                                    if(side>480) {
                                        val scaled=Bitmap.createScaledBitmap(decoded,decoded.width*480/side,decoded.height*480/side,true)
                                        if(scaled!==decoded) decoded.recycle()
                                        decoded=scaled
                                    }
                                    decoded
                                } finally {file.delete()}
                            }
                            val bytes=ByteArrayOutputStream()
                            bmp.compress(Bitmap.CompressFormat.JPEG,85,bytes)
                            bmp.recycle()
                            bytes.toByteArray()
                        } else {
                            val file=File.createTempFile("photo-",".tmp",host.cacheDir)
                            try {
                                resolver.openInputStream(item)!!.use { input ->file.outputStream().use {input.copyTo(it)} }
                                compressScreenshot(file.path,call.argument<Int>("limit")?:70000)
                            } finally {file.delete()}
                        }
                    }
                }
                host.runOnUiThread { if(result.isSuccess)reply.success(result.getOrNull()) else reply.error("photo","无法打开图片，请重新授权或更换图片",null) }
            }
        }
    }
}
