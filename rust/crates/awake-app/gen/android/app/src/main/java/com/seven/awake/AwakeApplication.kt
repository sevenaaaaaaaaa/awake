package com.seven.awake

import android.app.Application
import android.content.pm.PackageManager
import android.os.Build
import android.provider.MediaStore
import org.json.JSONArray
import org.json.JSONObject

/**
 * 供 Rust 侧通过 JNI 调用的系统媒体库入口。
 *
 * 为什么挂在 Application 上：tao 把 ndk_context 的 context 初始化成
 * `getApplicationContext()`，Rust 拿到的就是这一个对象；挂在 Activity 上的方法
 * 从原生线程调用会找不到（AttachedThread 的 FindClass 用系统类加载器）。
 */
class AwakeApplication : Application() {
  /** 读音频需要的运行时权限：API 33 起是分类型的 READ_MEDIA_AUDIO，之前是读存储。 */
  fun audioPermission(): String =
    if (Build.VERSION.SDK_INT >= 33) "android.permission.READ_MEDIA_AUDIO"
    else "android.permission.READ_EXTERNAL_STORAGE"

  fun hasAudioPermission(): Boolean =
    checkSelfPermission(audioPermission()) == PackageManager.PERMISSION_GRANTED

  /**
   * 列出系统媒体库里的音乐文件。
   *
   * 返回 `{"granted": Boolean, "files": [{"path": "..."}]}`。
   * 只收 `is_music != 0` 或未标注的条目：铃声、通知音、闹钟（is_music = 0）不进货。
   * 路径取 `_data` 列（有读音频权限时，Android 11 起允许按路径直读媒体文件）。
   */
  fun scanDeviceAudio(): String {
    val files = JSONArray()
    if (hasAudioPermission()) {
      val projection = arrayOf(MediaStore.Audio.Media.DATA)
      contentResolver.query(
        MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
        projection,
        // is_music 可能是 NULL（扫描器没写这个标志），SQL 里 NULL != 0 不成立，得单独收进来。
        "${MediaStore.Audio.Media.IS_MUSIC} != 0 OR ${MediaStore.Audio.Media.IS_MUSIC} IS NULL",
        null,
        "${MediaStore.Audio.Media.TITLE} ASC",
      )?.use { cursor ->
        val pathColumn = cursor.getColumnIndex(MediaStore.Audio.Media.DATA)
        if (pathColumn >= 0) {
          while (cursor.moveToNext()) {
            val path = cursor.getString(pathColumn)
            if (!path.isNullOrBlank()) {
              files.put(JSONObject().put("path", path))
            }
          }
        }
      }
    }
    return JSONObject()
      .put("granted", hasAudioPermission())
      .put("files", files)
      .toString()
  }
}
