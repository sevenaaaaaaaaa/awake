# Add project specific ProGuard rules here.
# You can control the set of applied configuration files using the
# proguardFiles setting in build.gradle.
#
# For more details, see
#   http://developer.android.com/guide/developing/tools/proguard.html

# If your project uses WebView with JS, uncomment the following
# and specify the fully qualified class name to the JavaScript interface
# class:
#-keepclassmembers class fqcn.of.javascript.interface.for.webview {
#   public *;
#}

# Uncomment this to preserve the line number information for
# debugging stack traces.
#-keepattributes SourceFile,LineNumberTable

# If you keep the line number information, uncomment this to
# hide the original source file name.
#-renamesourcefileattribute SourceFile
# Rust 侧经 JNI 按名字调 AwakeApplication 的方法（scanDeviceAudio / audioPermission / hasAudioPermission）。
# R8 看不到这种引用，会把方法改名或删掉，release 包一扫描就抛 NoSuchMethodError。
-keep class com.seven.awake.AwakeApplication { *; }
