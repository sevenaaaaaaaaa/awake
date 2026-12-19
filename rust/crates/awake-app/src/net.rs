//! 网络出口：把系统代理（macOS scutil / Windows Internet Settings）接进 reqwest 客户端。
//!
//! 插件 / Plex 的海外请求在直连网络下经常超时（「在线源全部报错」的根因之一）。
//! 用户开 Clash 等工具的**系统代理**后，这里读到的代理会让所有来源请求走出口——
//! reqwest 默认只读环境变量，不读系统代理，所以必须自己接。
//! 排除名单（ExceptionsList / ProxyOverride）同样尊重：LAN 里的 NAS 不走代理。

use parking_lot::Mutex;
#[cfg(target_os = "macos")]
use std::process::Command;
use std::time::{Duration, Instant};

const CACHE_TTL: Duration = Duration::from_secs(3);

/// 系统代理解析结果：代理地址 + 排除名单（Clash 等工具的「绕过列表」）。
#[derive(Debug, Clone, Default)]
struct SystemProxy {
    url: Option<String>,
    exceptions: Vec<String>,
}

static CACHE: Mutex<Option<(Instant, SystemProxy)>> = Mutex::new(None);

/// 读系统代理（scutil --proxy），缓存 3 秒——scutil 每次调用是一次 Mach IPC，
/// 插件请求可能很密集，不值得每次都读。保持私有：pub 接口只留 system_proxy_for，
/// 免得私有类型漏进公开接口（private_interfaces 警告）。
fn system_proxy() -> SystemProxy {
    {
        let cache = CACHE.lock();
        if let Some((at, proxy)) = cache.as_ref() {
            if at.elapsed() < CACHE_TTL {
                return proxy.clone();
            }
        }
    }
    let fresh = read_system_proxy();
    *CACHE.lock() = Some((Instant::now(), fresh.clone()));
    fresh
}

/// 目标主机命中排除名单时返回 None——LAN 里的 NAS / 本地服务不走代理。
pub fn system_proxy_for(host: &str) -> Option<String> {
    let proxy = system_proxy();
    let url = proxy.url?;
    if host_matches_exceptions(host, &proxy.exceptions) {
        return None;
    }
    Some(url)
}

#[cfg(target_os = "macos")]
fn read_system_proxy() -> SystemProxy {
    read_scutil_proxy()
}

#[cfg(target_os = "windows")]
fn read_system_proxy() -> SystemProxy {
    read_windows_registry_proxy()
}

#[cfg(not(any(target_os = "macos", target_os = "windows")))]
fn read_system_proxy() -> SystemProxy {
    SystemProxy::default()
}

#[cfg(target_os = "macos")]
fn read_scutil_proxy() -> SystemProxy {
    let mut proxy = SystemProxy::default();
    let Ok(out) = Command::new("scutil").arg("--proxy").output() else {
        return proxy;
    };
    let text = String::from_utf8_lossy(&out.stdout);
    let get = |key: &str| -> Option<String> {
        text.lines().find_map(|line| {
            let (k, v) = line.split_once(" : ")?;
            k.trim()
                .eq_ignore_ascii_case(key)
                .then(|| v.trim().to_string())
        })
    };
    let on = |key: &str| get(key).is_some_and(|v| v == "1");
    // HTTPS 代理以 http:// 形式交给 reqwest：对 https 目标会走 CONNECT，覆盖面最大。
    if on("HTTPSEnable") {
        if let (Some(host), Some(port)) = (get("HTTPSProxy"), get("HTTPSPort")) {
            if !host.is_empty() && port.parse::<u16>().is_ok() {
                proxy.url = Some(format!("http://{host}:{port}"));
            }
        }
    } else if on("HTTPEnable") {
        if let (Some(host), Some(port)) = (get("HTTPProxy"), get("HTTPPort")) {
            if !host.is_empty() && port.parse::<u16>().is_ok() {
                proxy.url = Some(format!("http://{host}:{port}"));
            }
        }
    } else if on("SOCKSEnable") {
        if let (Some(host), Some(port)) = (get("SOCKSProxy"), get("SOCKSPort")) {
            if !host.is_empty() && port.parse::<u16>().is_ok() {
                proxy.url = Some(format!("socks5://{host}:{port}"));
            }
        }
    }
    // ExceptionsList 是跨行集合：{ a, b, 192.168.0.0/16, *.local }
    if let Some(start_line) = text
        .lines()
        .position(|l| l.trim_start().starts_with("ExceptionsList"))
    {
        let mut items = String::new();
        for line in text.lines().skip(start_line) {
            let trimmed = line.trim();
            items.push_str(trimmed);
            if trimmed.ends_with('}') {
                break;
            }
            items.push(' ');
        }
        let inner = items
            .split_once('{')
            .and_then(|(_, rest)| rest.split_once('}'))
            .map(|(body, _)| body)
            .unwrap_or("");
        proxy.exceptions = inner
            .split(',')
            .map(|item| item.trim().to_lowercase())
            .filter(|item| !item.is_empty())
            .collect();
    }
    proxy
}

#[cfg(any(target_os = "windows", test))]
fn parse_windows_proxy(server: &str, override_list: &str) -> SystemProxy {
    let mut proxy = SystemProxy::default();
    let trimmed = server.trim();
    if !trimmed.is_empty() {
        if trimmed.contains('=') {
            // 形态：http=127.0.0.1:7890;https=127.0.0.1:7890;socks=127.0.0.1:7891
            let mut https = None;
            let mut http = None;
            let mut socks = None;
            for entry in trimmed.split(';') {
                let Some((scheme, addr)) = entry.split_once('=') else {
                    continue;
                };
                let addr = addr.trim();
                if addr.is_empty() {
                    continue;
                }
                match scheme.trim().to_ascii_lowercase().as_str() {
                    "https" => https = Some(addr.to_string()),
                    "http" => http = Some(addr.to_string()),
                    "socks" | "socks5" => socks = Some(addr.to_string()),
                    _ => {}
                }
            }
            if let Some(addr) = https.or(http) {
                proxy.url = Some(if addr.contains("://") {
                    addr
                } else {
                    format!("http://{addr}")
                });
            } else if let Some(addr) = socks {
                proxy.url = Some(if addr.contains("://") {
                    addr
                } else {
                    format!("socks5://{addr}")
                });
            }
        } else {
            proxy.url = Some(if trimmed.contains("://") {
                trimmed.to_string()
            } else {
                format!("http://{trimmed}")
            });
        }
    }
    proxy.exceptions = override_list
        .split([';', ','])
        .map(|item| item.trim().to_lowercase())
        .filter(|item| !item.is_empty())
        .collect();
    proxy
}

#[cfg(target_os = "windows")]
fn read_windows_registry_proxy() -> SystemProxy {
    use windows_sys::Win32::Foundation::ERROR_SUCCESS;
    use windows_sys::Win32::System::Registry::{
        RegCloseKey, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER, KEY_READ,
        REG_DWORD, REG_EXPAND_SZ, REG_SZ,
    };

    fn wide(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    unsafe fn query_dword(key: HKEY, name: &str) -> Option<u32> {
        let name_w = wide(name);
        let mut kind = 0u32;
        let mut value = 0u32;
        let mut size = std::mem::size_of::<u32>() as u32;
        let status = RegQueryValueExW(
            key,
            name_w.as_ptr(),
            std::ptr::null(),
            &mut kind,
            &mut value as *mut u32 as *mut u8,
            &mut size,
        );
        if status == ERROR_SUCCESS && kind == REG_DWORD {
            Some(value)
        } else {
            None
        }
    }

    unsafe fn query_string(key: HKEY, name: &str) -> Option<String> {
        let name_w = wide(name);
        let mut kind = 0u32;
        let mut size = 0u32;
        let status = RegQueryValueExW(
            key,
            name_w.as_ptr(),
            std::ptr::null(),
            &mut kind,
            std::ptr::null_mut(),
            &mut size,
        );
        if status != ERROR_SUCCESS || size == 0 || (kind != REG_SZ && kind != REG_EXPAND_SZ) {
            return None;
        }
        let mut buf = vec![0u16; (size as usize).div_ceil(2)];
        let status = RegQueryValueExW(
            key,
            name_w.as_ptr(),
            std::ptr::null(),
            &mut kind,
            buf.as_mut_ptr() as *mut u8,
            &mut size,
        );
        if status != ERROR_SUCCESS {
            return None;
        }
        let end = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
        Some(String::from_utf16_lossy(&buf[..end]))
    }

    let subkey = wide(r"Software\Microsoft\Windows\CurrentVersion\Internet Settings");
    let mut key: HKEY = std::ptr::null_mut();
    unsafe {
        if RegOpenKeyExW(HKEY_CURRENT_USER, subkey.as_ptr(), 0, KEY_READ, &mut key)
            != ERROR_SUCCESS
        {
            return SystemProxy::default();
        }
        let enabled = query_dword(key, "ProxyEnable").unwrap_or(0) != 0;
        let result = if enabled {
            let server = query_string(key, "ProxyServer").unwrap_or_default();
            let overrides = query_string(key, "ProxyOverride").unwrap_or_default();
            parse_windows_proxy(&server, &overrides)
        } else {
            SystemProxy::default()
        };
        RegCloseKey(key);
        result
    }
}

fn host_matches_exceptions(host: &str, exceptions: &[String]) -> bool {
    let host = host.trim_start_matches('.').to_lowercase();
    exceptions.iter().any(|pattern| {
        if pattern == "<local>" {
            return !host.contains('.');
        }
        if pattern.contains('/') {
            return ipv4_in_cidr(&host, pattern);
        }
        if pattern.contains('*') {
            return wildcard_match(pattern, &host);
        }
        host == pattern.trim_start_matches('.')
    })
}

/// 只支持 IPv4 的 CIDR 前缀比较；IPv6 交给精确/通配规则兜底。
fn ipv4_in_cidr(host: &str, cidr: &str) -> bool {
    let Some((net, prefix)) = cidr.split_once('/') else {
        return false;
    };
    let Ok(prefix) = prefix.parse::<u32>() else {
        return false;
    };
    if prefix > 32 {
        return false;
    }
    let ip_to_u32 = |s: &str| -> Option<u32> {
        let octets: Vec<u32> = s.split('.').filter_map(|o| o.parse().ok()).collect();
        if octets.len() != 4 {
            return None;
        }
        Some((octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3])
    };
    let (Some(ip), Some(net)) = (ip_to_u32(host), ip_to_u32(net)) else {
        return false;
    };
    let mask = if prefix == 0 { 0 } else { u32::MAX << (32 - prefix) };
    ip & mask == net & mask
}

/// 极简通配：* 匹配任意序列，与 Clash 排除写法（*.local、192.168.*）一致。
fn wildcard_match(pattern: &str, text: &str) -> bool {
    let pat: Vec<char> = pattern.chars().collect();
    let txt: Vec<char> = text.chars().collect();
    let (mut pi, mut ti, mut star, mut mark) = (0usize, 0usize, usize::MAX, 0usize);
    while ti < txt.len() {
        if pi < pat.len() && (pat[pi] == '?' || pat[pi] == txt[ti]) {
            pi += 1;
            ti += 1;
        } else if pi < pat.len() && pat[pi] == '*' {
            star = pi;
            mark = ti;
            pi += 1;
        } else if star != usize::MAX {
            pi = star + 1;
            mark += 1;
            ti = mark;
        } else {
            return false;
        }
    }
    while pi < pat.len() && pat[pi] == '*' {
        pi += 1;
    }
    pi == pat.len()
}

/// 给 reqwest 客户端构建器挂上系统代理（若系统代理开启且目标不在排除名单）。
pub fn apply(
    builder: reqwest::blocking::ClientBuilder,
    host: Option<&str>,
) -> reqwest::blocking::ClientBuilder {
    let Some(host) = host else {
        return builder;
    };
    if let Some(url) = system_proxy_for(host) {
        if let Ok(proxy) = reqwest::Proxy::all(&url) {
            return builder.proxy(proxy);
        }
    }
    builder
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_windows_proxy_server_and_overrides() {
        let simple = parse_windows_proxy("127.0.0.1:7890", "localhost;192.168.*;<local>");
        assert_eq!(simple.url.as_deref(), Some("http://127.0.0.1:7890"));
        assert!(host_matches_exceptions("localhost", &simple.exceptions));
        assert!(host_matches_exceptions("my-nas", &simple.exceptions));
        assert!(host_matches_exceptions("192.168.1.20", &simple.exceptions));
        assert!(!host_matches_exceptions("app.plex.tv", &simple.exceptions));

        let per_scheme = parse_windows_proxy(
            "http=127.0.0.1:7890;https=127.0.0.1:7891;socks=127.0.0.1:7892",
            "",
        );
        assert_eq!(per_scheme.url.as_deref(), Some("http://127.0.0.1:7891"));

        let socks_only = parse_windows_proxy("socks=127.0.0.1:1080", "");
        assert_eq!(socks_only.url.as_deref(), Some("socks5://127.0.0.1:1080"));
    }
}
