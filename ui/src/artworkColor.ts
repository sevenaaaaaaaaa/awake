/**
 * 从封面图片提取克制的环境主色（RGB 三元组，例如 "128, 146, 178"）。
 * 带内存缓存；图片不可读或跨域受限时退回中性色，绝不抛错。
 */
const cache = new Map<string, string>();

const FALLBACK_DARK = "138, 152, 178";
const FALLBACK_LIGHT = "92, 108, 138";

export function fallbackTint(isLight: boolean): string {
  return isLight ? FALLBACK_LIGHT : FALLBACK_DARK;
}

export function extractArtworkTint(
  src: string | null | undefined,
  isLight: boolean,
): Promise<string> {
  if (!src) return Promise.resolve(fallbackTint(isLight));
  const key = `${src}|${isLight ? "L" : "D"}`;
  const hit = cache.get(key);
  if (hit) return Promise.resolve(hit);

  return new Promise((resolve) => {
    const img = new Image();
    img.crossOrigin = "anonymous";
    img.onload = () => {
      try {
        const canvas = document.createElement("canvas");
        canvas.width = 8;
        canvas.height = 8;
        const ctx = canvas.getContext("2d");
        if (!ctx) {
          resolve(fallbackTint(isLight));
          return;
        }
        ctx.drawImage(img, 0, 0, 8, 8);
        const data = ctx.getImageData(0, 0, 8, 8).data;
        let r = 0;
        let g = 0;
        let b = 0;
        let n = 0;
        for (let i = 0; i < data.length; i += 4) {
          if (data[i + 3] < 128) continue;
          r += data[i];
          g += data[i + 1];
          b += data[i + 2];
          n += 1;
        }
        if (!n) {
          resolve(fallbackTint(isLight));
          return;
        }
        r /= n;
        g /= n;
        b /= n;
        // 温和收拢亮度区间，避免亮封面过曝或黑封面死黑
        const lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        const minLum = isLight ? 72 : 84;
        const maxLum = isLight ? 148 : 176;
        const target = Math.max(minLum, Math.min(maxLum, lum));
        const scale = target / Math.max(24, lum);
        const cr = Math.round(Math.min(240, r * scale));
        const cg = Math.round(Math.min(240, g * scale));
        const cb = Math.round(Math.min(240, b * scale));
        const rgb = `${cr}, ${cg}, ${cb}`;
        if (cache.size > 64) cache.clear();
        cache.set(key, rgb);
        resolve(rgb);
      } catch {
        resolve(fallbackTint(isLight));
      }
    };
    img.onerror = () => resolve(fallbackTint(isLight));
    img.src = src;
  });
}
