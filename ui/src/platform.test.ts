import test from "node:test";
import assert from "node:assert/strict";

import { detectPlatform } from "./platform.ts";

test("detectPlatform 正确识别 Android、Windows、macOS 与其它平台", () => {
  assert.equal(
    detectPlatform(
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
      "Win32",
    ),
    "windows",
  );
  assert.equal(
    detectPlatform(
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15",
      "MacIntel",
    ),
    "macos",
  );
  assert.equal(
    detectPlatform(
      "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36",
      "Linux x86_64",
    ),
    "other",
  );
  // Android WebView：platform 报 Linux，靠 UA 里的 Android 认。
  assert.equal(
    detectPlatform(
      "Mozilla/5.0 (Linux; Android 16; Pixel Tablet) AppleWebKit/537.36 Chrome/140.0.0.0 Mobile Safari/537.36",
      "Linux armv81",
    ),
    "android",
  );
});
