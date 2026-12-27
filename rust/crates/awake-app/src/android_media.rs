//! Android 系统媒体库：经 JNI 调 `AwakeApplication.scanDeviceAudio()`。
//!
//! 桌面端靠文件夹/文件选择器拿路径；Android 没有等价物，曲库入口改为扫系统媒体库。
//! 权限由 `MainActivity` 在启动时申请，这里只负责问媒体库要清单并把 JSON 变成路径。
use serde::Deserialize;

#[derive(Deserialize)]
struct ScanPayload {
    granted: bool,
    #[serde(default)]
    files: Vec<ScanFile>,
}

#[derive(Deserialize)]
struct ScanFile {
    path: String,
}

/// 与桌面端文件选择器的过滤器保持一致：只收能解码的音频扩展名。
const AUDIO_EXTENSIONS: &[&str] = &[
    "flac", "alac", "mp3", "m4a", "m4b", "aac", "wav", "aiff", "aif", "ogg", "opus", "caf",
];

fn has_audio_extension(path: &str) -> bool {
    std::path::Path::new(path)
        .extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| {
            let ext = ext.to_ascii_lowercase();
            AUDIO_EXTENSIONS.contains(&ext.as_str())
        })
        .unwrap_or(false)
}

/// 把媒体库返回的 JSON 变成路径清单；未授权时如实报错，不返回空清单假装「没有音乐」。
pub fn parse_scan_payload(json: &str) -> Result<Vec<String>, String> {
    let payload: ScanPayload =
        serde_json::from_str(json).map_err(|e| format!("系统媒体库返回的数据无法解析：{e}"))?;
    if !payload.granted {
        return Err("需要读取音频文件的权限：请在系统设置 → 应用 → Awake → 权限里允许「音乐和音频」，然后重试".into());
    }
    Ok(payload
        .files
        .into_iter()
        .map(|file| file.path)
        .filter(|path| has_audio_extension(path))
        .collect())
}

#[cfg(target_os = "android")]
pub fn scan_device_audio() -> Result<Vec<String>, String> {
    use jni::objects::JObject;
    use jni::JavaVM;

    let context = ndk_context::android_context();
    // SAFETY: 两个指针由 tao 在应用启动时写入 ndk_context，进程内一直有效；
    // from_raw 只做包装，不解引用。
    let vm = unsafe { JavaVM::from_raw(context.vm().cast()) }
        .map_err(|e| format!("无法连接 Android 运行时：{e}"))?;
    let application = unsafe { JObject::from_raw(context.context().cast()) };
    let mut env = vm
        .attach_current_thread()
        .map_err(|e| format!("无法连接 Android 运行时：{e}"))?;
    let result = env
        .call_method(&application, "scanDeviceAudio", "()Ljava/lang/String;", &[])
        .map_err(|e| format!("调用系统媒体库失败：{e}"))?;
    let value = result
        .l()
        .map_err(|e| format!("调用系统媒体库失败：{e}"))?;
    let text: String = env
        .get_string(&value.into())
        .map_err(|e| format!("调用系统媒体库失败：{e}"))?
        .into();
    parse_scan_payload(&text)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keeps_supported_audio_and_drops_everything_else() {
        let json = r#"{"granted":true,"files":[
            {"path":"/storage/emulated/0/Music/a.FLAC"},
            {"path":"/storage/emulated/0/Music/b.mp3"},
            {"path":"/storage/emulated/0/Music/cover.jpg"},
            {"path":"/storage/emulated/0/Music/noext"},
            {"path":"/storage/emulated/0/Music/c.opus"}
        ]}"#;
        assert_eq!(
            parse_scan_payload(json).unwrap(),
            vec![
                "/storage/emulated/0/Music/a.FLAC".to_string(),
                "/storage/emulated/0/Music/b.mp3".to_string(),
                "/storage/emulated/0/Music/c.opus".to_string(),
            ]
        );
    }

    #[test]
    fn denied_permission_is_an_error_not_an_empty_library() {
        let err = parse_scan_payload(r#"{"granted":false,"files":[]}"#).unwrap_err();
        assert!(err.contains("权限"), "{err}");
    }

    #[test]
    fn granted_but_empty_is_an_empty_library() {
        assert!(parse_scan_payload(r#"{"granted":true,"files":[]}"#)
            .unwrap()
            .is_empty());
    }

    #[test]
    fn malformed_payload_explains_itself() {
        let err = parse_scan_payload("not json").unwrap_err();
        assert!(err.contains("无法解析"), "{err}");
    }
}
