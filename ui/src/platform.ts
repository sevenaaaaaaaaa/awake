export type DesktopPlatform = "macos" | "windows" | "other";

export function detectPlatform(
  userAgent?: string,
  platform?: string,
): DesktopPlatform {
  const ua = (
    userAgent ??
    (typeof navigator !== "undefined" ? navigator.userAgent : "")
  ).toLowerCase();
  const plat = (
    platform ??
    (typeof navigator !== "undefined" ? navigator.platform : "")
  ).toLowerCase();
  if (plat.includes("win") || ua.includes("windows")) {
    return "windows";
  }
  if (plat.includes("mac") || ua.includes("mac os") || ua.includes("macintosh")) {
    return "macos";
  }
  return "other";
}

export const currentPlatform: DesktopPlatform = detectPlatform();
export const isMac = currentPlatform === "macos";
export const isWindows = currentPlatform === "windows";

export const modKey = isMac ? "⌘" : "Ctrl";
export const modShortcutK = isMac ? "⌘K" : "Ctrl+K";
export const fileManagerName = isMac
  ? "Finder"
  : isWindows
    ? "文件资源管理器"
    : "文件管理器";
export const credentialStoreName = isMac ? "系统钥匙串" : "本机凭据存储";
export const ffmpegInstallCmd = isWindows
  ? "winget install Gyan.FFmpeg"
  : "brew install ffmpeg";

export function applyPlatformAttribute(): void {
  if (typeof document !== "undefined") {
    document.documentElement.dataset.platform = currentPlatform;
  }
}
