package com.seven.awake

import android.content.pm.PackageManager
import android.os.Bundle
import androidx.activity.enableEdgeToEdge

class MainActivity : TauriActivity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    enableEdgeToEdge()
    super.onCreate(savedInstanceState)
    requestAudioPermissionIfNeeded()
  }

  /**
   * 启动时申请读音频权限。Awake 的曲库来自系统媒体库，没有这个权限就只能是空库；
   * 用户拒绝也不影响联网来源，后端会在扫描时如实返回「未授权」。
   */
  private fun requestAudioPermissionIfNeeded() {
    val app = application as? AwakeApplication ?: return
    val permission = app.audioPermission()
    if (checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
      requestPermissions(arrayOf(permission), AUDIO_PERMISSION_REQUEST)
    }
  }

  companion object {
    private const val AUDIO_PERMISSION_REQUEST = 7001
  }
}
