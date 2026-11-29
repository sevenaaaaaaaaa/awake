<script setup lang="ts">
/**
 * 专辑墙：曲库页的五种呈现（0.9.54）。
 * - grid     网格墙（原 .album-grid 语言，基准）
 * - energy   能量场墙：封面主色作环境泛光，播放中的专辑画光弧，滚动分批浮现
 * - film     地平线胶片带：封面坐在 62% 海平线上，底层声波山峦滚动（耳形同语言）
 * - galaxy   螺旋星系：三条旋臂 canvas，中心=曲目最多的专辑，缓慢自转、点击即听
 * - spectrum 色谱墙：全库按封面主色排成光谱，「按颜色找歌」
 * 呈现模式默认跟随耳形主题（封面→能量场、地平线→胶片带、螺旋→星系），可手动切换。
 * 主色提取：有封面时降采样算平均色相，失败/无图回退 seed 哈希色相（如实兜底）。
 */
import { computed, nextTick, onBeforeUnmount, onMounted, ref, watch } from "vue";
import { artUrl } from "./bridge";
import Artwork from "./Artwork.vue";
import Icon from "./Icon.vue";
import type { Album } from "./types";

export type WallMode = "grid" | "energy" | "film" | "galaxy" | "spectrum";

const props = defineProps<{
  albums: Album[];
  mode: WallMode;
  playingAlbumId: string | null;
}>();
const emit = defineEmits<{ open: [album: Album]; mode: [m: WallMode] }>();

const MODES: Array<{ id: WallMode; label: string }> = [
  { id: "grid", label: "网格" },
  { id: "energy", label: "能量场" },
  { id: "film", label: "胶片带" },
  { id: "galaxy", label: "星系" },
  { id: "spectrum", label: "色谱" },
];

/** seed 哈希色相：无封面/提取失败时的兜底（与 Artwork 的哈希同族）。 */
function hashHue(text: string): number {
  const n = [...text].reduce((a, c) => ((a * 31) ^ c.charCodeAt(0)) >>> 0, 2166136261);
  return n % 360;
}

/** 封面主色相：降采样 10×10 取平均色相（饱和度太低的像素跳过，避免灰图全同相）。 */
const hues = ref<Map<string, number>>(new Map());
const hueOf = (a: Album): number => hues.value.get(a.id) ?? hashHue(a.title);
let hueToken = 0;
watch(
  () => props.albums,
  async (albums) => {
    const token = ++hueToken;
    for (const a of albums) {
      if (hues.value.has(a.id)) continue;
      const path = a.artwork_path;
      if (!path) continue;
      try {
        const img = new Image();
        const url = artUrl(path);
        if (!url) continue;
        img.src = url;
        await img.decode();
        if (token !== hueToken) return;
        const c = document.createElement("canvas");
        c.width = 10;
        c.height = 10;
        const g = c.getContext("2d", { willReadFrequently: true })!;
        g.drawImage(img, 0, 0, 10, 10);
        const px = g.getImageData(0, 0, 10, 10).data;
        let sx = 0, sy = 0, wsum = 0;
        for (let i = 0; i < px.length; i += 4) {
          const r = px[i] / 255, gg = px[i + 1] / 255, b = px[i + 2] / 255;
          const max = Math.max(r, gg, b), min = Math.min(r, gg, b);
          const sat = max === 0 ? 0 : (max - min) / max;
          const w = sat * (px[i + 3] / 255);
          if (w < 0.04) continue;
          const d = max === min ? 0 : max === r ? ((gg - b) / (max - min) + 6) % 6 : max === gg ? (b - r) / (max - min) + 2 : (r - gg) / (max - min) + 4;
          sx += Math.cos((d * 60) * (Math.PI / 180)) * w;
          sy += Math.sin((d * 60) * (Math.PI / 180)) * w;
          wsum += w;
        }
        let hue = hashHue(a.title);
        if (wsum > 0) {
          hue = ((Math.atan2(sy, sx) / (Math.PI / 180)) + 360) % 360;
        }
        hues.value.set(a.id, hue);
      } catch {
        hues.value.set(a.id, hashHue(a.title));
      }
    }
  },
  { immediate: true, deep: false },
);

// ── 光弧 / 山峦 / 星系 canvas ──
const rays = ref<HTMLCanvasElement | null>(null);
const waves = ref<HTMLCanvasElement | null>(null);
const galaxy = ref<HTMLCanvasElement | null>(null);
const light = () => document.documentElement.classList.contains("light");
let raf = 0;
/** 画布嵌在页面容器里，一切坐标以画布自身 client 尺寸为准（不是窗口）。 */
function fit(c: HTMLCanvasElement) {
  c.width = c.clientWidth * devicePixelRatio;
  c.height = c.clientHeight * devicePixelRatio;
  c.getContext("2d")!.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
}
const isLight = ref(false);
let skinObserver: MutationObserver | null = null;
onMounted(() => {
  isLight.value = light();
  skinObserver = new MutationObserver(() => (isLight.value = light()));
  skinObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });
});
onBeforeUnmount(() => {
  if (raf) cancelAnimationFrame(raf);
  skinObserver?.disconnect();
});

/** 播放中专辑的能量场光弧：跟着 DOM 里的封面元素走（画布 fixed 全屏，坐标即视口）。 */
function drawRays(now: number) {
  const cv = rays.value;
  const rc = cv?.getContext("2d");
  if (!rc || !cv) return;
  rc.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
  rc.clearRect(0, 0, cv.clientWidth, cv.clientHeight);
  const host = document.documentElement.querySelector(".wall-energy");
  const el = host?.querySelector(`[data-album="${props.playingAlbumId}"] .cov`) as HTMLElement | null;
  if (!el) return;
  const b = el.getBoundingClientRect();
  const cb = cv.getBoundingClientRect();
  if (b.bottom < cb.top || b.top > cb.bottom) return;
  const x = b.left - cb.left + b.width / 2;
  const y = b.top - cb.top + b.height / 2;
  const R = b.width / 2;
  const t = now / 1000;
  for (let k = 0; k < 48; k++) {
    const ang = (k / 48) * Math.PI * 2 + t * 0.25;
    const e = 0.4 + 0.6 * Math.abs(Math.sin(t * 1.4 + k * 0.7));
    const col = light() ? "63,76,192" : "142,162,255";
    rc.strokeStyle = `rgba(${col},${(0.45 * e).toFixed(3)})`;
    rc.lineWidth = 2;
    rc.lineCap = "round";
    rc.beginPath();
    rc.moveTo(x + Math.cos(ang) * (R + 6), y + Math.sin(ang) * (R + 6));
    rc.lineTo(x + Math.cos(ang) * (R + 8 + e * Math.min(48, R * 0.42)), y + Math.sin(ang) * (R + 8 + e * Math.min(48, R * 0.42)));
    rc.stroke();
  }
}

/** 胶片带的三层声波山峦（62% 海平线，耳形同款；坐标基于画布容器）。 */
const filmStrip = ref<HTMLDivElement | null>(null);
const filmDrag = ref(false);
function drawWaves(now: number) {
  const cv = waves.value;
  const wc = cv?.getContext("2d");
  if (!wc || !cv) return;
  wc.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
  const W = cv.clientWidth;
  const H = cv.clientHeight;
  wc.clearRect(0, 0, W, H);
  const t = now / 1000;
  const hy = H * 0.62;
  const beat = Math.pow(Math.max(0, Math.sin(t * Math.PI * 2 * 0.95)), 4);
  for (const p of [1, 2, 3]) {
    const amp = (light() ? 110 : 140) * (p === 1 ? 1 : p === 2 ? 0.66 : 0.4);
    wc.beginPath();
    wc.moveTo(0, hy);
    for (let i = 0; i < 96; i++) {
      const v = Math.min(1, 0.28 + 0.3 * Math.sin(t * 1.1 + i * 0.2 + p) + 0.22 * Math.abs(Math.sin(t * 0.6 + i * 0.05 + p * 2)));
      wc.lineTo((i / 95) * W, hy + v * amp + Math.sin(t * 0.9 + i * 0.12 + p) * 3);
    }
    wc.lineTo(W, hy);
    const al = light() ? [0.3, 0.2, 0.12][p - 1] : [0.36, 0.26, 0.15][p - 1];
    const g = wc.createLinearGradient(0, hy, 0, hy + amp);
    g.addColorStop(0, light() ? `rgba(61,75,196,${al + 0.14})` : `rgba(159,180,255,${al + 0.1})`);
    g.addColorStop(1, "rgba(0,0,0,0)");
    wc.fillStyle = g;
    wc.fill();
    wc.strokeStyle = light() ? "rgba(61,75,196,.4)" : "rgba(159,180,255,.34)";
    wc.lineWidth = 1.1;
    wc.stroke();
  }
  // 播放中的专辑在海平面上闪光
  const el = document.querySelector(`.wall-film [data-album="${props.playingAlbumId}"] .cov`) as HTMLElement | null;
  if (el) {
    const b = el.getBoundingClientRect();
    const cb = cv.getBoundingClientRect();
    const x = b.left - cb.left + b.width / 2;
    wc.fillStyle = `rgba(255,214,150,${(0.22 + beat * 0.3).toFixed(3)})`;
    wc.beginPath();
    wc.arc(x, hy, b.width * (0.6 + beat * 0.07), Math.PI, 0);
    wc.fill();
  }
}

/** 星系：三条旋臂，rank 按曲目数（大碟居中）。几何存归一化 u，绘制时按画布尺寸现算。 */
const GALAXY_HINT = "中心 = 曲目最多的专辑 · 向外渐疏 · 点击封面听";
interface GalaxyItem { album: Album; ang: number; u: number; size: number }
const galaxyItems = computed<GalaxyItem[]>(() => {
  const ranked = [...props.albums].sort((a, b) => b.tracks.length - a.tracks.length);
  const perArm = Math.max(1, Math.ceil(ranked.length / 3));
  return ranked.map((a, rank) => {
    const arm = rank % 3;
    const pos = Math.floor(rank / 3) / Math.max(1, perArm - 1);
    const u = 0.1 + Math.pow(pos, 0.85) * 0.9;
    const ang = u * Math.PI * 4.6 + arm * ((Math.PI * 2) / 3) + (hashHue(a.title) % 5) * 0.04;
    return { album: a, ang, u, size: 22 + Math.min(1, a.tracks.length / 14) * 26 };
  });
});
let galaxyRot = 0;
let galaxyLast = 0;
const galaxyHover = ref<string | null>(null);
function drawGalaxy(now: number) {
  const cv = galaxy.value;
  const gc = cv?.getContext("2d");
  if (!gc || !cv) return;
  if (!galaxyLast) galaxyLast = now;
  galaxyRot += (now - galaxyLast) * 0.00004;
  galaxyLast = now;
  const W = cv.clientWidth;
  const H = cv.clientHeight;
  gc.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
  gc.clearRect(0, 0, W, H);
  const cx = W / 2;
  const cy = H / 2 + 12;
  const reach = Math.min(W, H) * 0.46;
  const t = now / 1000;
  // 星尘
  const dust = light() ? "rgba(61,75,196,.12)" : "rgba(210,220,255,.13)";
  gc.fillStyle = dust;
  for (let i = 0; i < 90; i++) {
    const sx = (Math.sin(i * 78.233) * 0.5 + 0.5) * W;
    const sy = (Math.sin(i * 12.9898) * 0.5 + 0.5) * H;
    gc.fillRect(sx, sy, 1.5, 1.5);
  }
  // 旋臂引导线（淡）
  gc.strokeStyle = light() ? "rgba(61,75,196,.16)" : "rgba(160,180,255,.12)";
  gc.lineWidth = 1;
  for (const armOff of [0, (Math.PI * 2) / 3, (Math.PI * 4) / 3]) {
    gc.beginPath();
    for (let u = 0; u <= 1.001; u += 0.02) {
      const uu = 0.1 + Math.pow(u, 0.85) * 0.9;
      const ang = uu * Math.PI * 4.6 + armOff + galaxyRot;
      const rad = 52 + uu * reach;
      const x = cx + Math.cos(ang) * rad;
      const y = cy + Math.sin(ang) * rad * 0.62;
      u === 0 ? gc.moveTo(x, y) : gc.lineTo(x, y);
    }
    gc.stroke();
  }
  // 中心光晕
  const glow = gc.createRadialGradient(cx, cy, 0, cx, cy, 120);
  const gc1 = light() ? "rgba(61,75,196,.2)" : "rgba(142,162,255,.18)";
  glow.addColorStop(0, gc1);
  glow.addColorStop(1, "rgba(0,0,0,0)");
  gc.fillStyle = glow;
  gc.fillRect(0, 0, W, H);
  // 封面
  for (const it of galaxyItems.value) {
    captureCover(it.album);
    const ang = it.ang + galaxyRot;
    const rad = 52 + it.u * reach;
    const x = cx + Math.cos(ang) * rad;
    const y = cy + Math.sin(ang) * rad * 0.62;
    const img = coverImgs.value.get(it.album.id);
    if (!img) continue;
    gc.save();
    gc.translate(x, y);
    gc.rotate(Math.sin(ang * 2) * 0.05);
    if (it.album.id === props.playingAlbumId) {
      const beat = Math.pow(Math.max(0, Math.sin(t * Math.PI * 2 * 0.95)), 6);
      gc.shadowColor = light() ? "rgba(63,76,192,.85)" : "rgba(142,162,255,.9)";
      gc.shadowBlur = 16 + beat * 14;
    } else if (it.album.id === galaxyHover.value) {
      gc.shadowColor = light() ? "rgba(63,76,192,.6)" : "rgba(200,212,255,.6)";
      gc.shadowBlur = 12;
    } else {
      gc.shadowColor = "rgba(0,0,0,.45)";
      gc.shadowBlur = 7;
    }
    gc.drawImage(img, -it.size / 2, -it.size / 2, it.size, it.size);
    gc.restore();
  }
}
function galaxyPick(e: PointerEvent) {
  const rect = galaxy.value!.getBoundingClientRect();
  const mx = e.clientX - rect.left;
  const my = e.clientY - rect.top;
  const cx = rect.width / 2;
  const cy = rect.height / 2 + 12;
  let best: GalaxyItem | null = null;
  let bestD = Infinity;
  for (const it of galaxyItems.value) {
    const ang = it.ang + galaxyRot;
    const rad = 52 + it.u * Math.min(rect.width, rect.height) * 0.46;
    const x = cx + Math.cos(ang) * rad;
    const y = cy + Math.sin(ang) * rad * 0.62;
    const d = Math.abs(mx - x) + Math.abs(my - y);
    if (d < it.size * 0.62 && d < bestD) {
      best = it;
      bestD = d;
    }
  }
  if (best) emit("open", best.album);
}
function galaxyMove(e: PointerEvent) {
  const rect = galaxy.value!.getBoundingClientRect();
  const mx = e.clientX - rect.left;
  const my = e.clientY - rect.top;
  const cx = rect.width / 2;
  const cy = rect.height / 2 + 12;
  let found: string | null = null;
  for (const it of galaxyItems.value) {
    const ang = it.ang + galaxyRot;
    const rad = 52 + it.u * Math.min(rect.width, rect.height) * 0.46;
    const x = cx + Math.cos(ang) * rad;
    const y = cy + Math.sin(ang) * rad * 0.62;
    if (Math.abs(mx - x) + Math.abs(my - y) < it.size * 0.62) {
      found = it.album.id;
      break;
    }
  }
  galaxyHover.value = found;
  if (galaxy.value) galaxy.value.style.cursor = found ? "pointer" : "default";
}

/** 胶片带封面尺寸：曲数越多碟越大（12 首上下到顶）。 */
const filmSize = (a: Album) => 110 + Math.min(1, a.tracks.length / 14) * 62;

/** 星系 canvas 直接画封面位图：64×64 离屏画布（真封面异步补上，无封面用主色底）。 */
const coverImgs = ref<Map<string, HTMLCanvasElement>>(new Map());
function captureCover(a: Album) {
  if (coverImgs.value.has(a.id)) return;
  const c = document.createElement("canvas");
  c.width = 64;
  c.height = 64;
  const g = c.getContext("2d")!;
  g.fillStyle = `hsl(${hueOf(a)} 45% ${light() ? 62 : 30}%)`;
  g.fillRect(0, 0, 64, 64);
  coverImgs.value.set(a.id, c);
  const path = a.artwork_path;
  if (path) {
    const img = new Image();
    const url = artUrl(path);
    if (!url) return;
    img.src = url;
    img
      .decode()
      .then(() => {
        g.clearRect(0, 0, 64, 64);
        g.drawImage(img, 0, 0, 64, 64);
        coverImgs.value.set(a.id, c);
      })
      .catch(() => {});
  }
}

/** 胶片带拖拽横滚。 */
function filmDown(e: PointerEvent) {
  const strip = filmStrip.value!;
  strip.setPointerCapture(e.pointerId);
  strip.dataset.sx = String(e.clientX);
  strip.dataset.sl = String(strip.scrollLeft);
  filmDrag.value = true;
}
function filmMove(e: PointerEvent) {
  if (!filmDrag.value) return;
  const strip = filmStrip.value!;
  strip.scrollLeft = Number(strip.dataset.sl) - (e.clientX - Number(strip.dataset.sx));
}
function filmUp() {
  filmDrag.value = false;
}

// ── 渲染循环 ──
/** 切模式后画布可能还没完成布局（clientWidth=0）：连续几帧等布局再 fit。 */
function fitWhenLaidOut(c: HTMLCanvasElement, tries = 12) {
  const attempt = (left: number) => {
    if (!c.isConnected) return;
    if (c.clientWidth > 0 && c.clientHeight > 0) {
      fit(c);
      return;
    }
    if (left > 0) requestAnimationFrame(() => attempt(left - 1));
  };
  requestAnimationFrame(() => attempt(tries));
}
watch(
  () => props.mode,
  (m) => {
    if (raf) cancelAnimationFrame(raf);
    raf = 0;
    galaxyLast = 0;
    nextTick(() => {
      if (m === "energy" && rays.value) fitWhenLaidOut(rays.value);
      else if (m === "film" && waves.value) fitWhenLaidOut(waves.value);
      else if (m === "galaxy" && galaxy.value) fitWhenLaidOut(galaxy.value);
    });
    if (m === "energy" || m === "film" || m === "galaxy") {
      const draw = (now: number) => {
        if (props.mode === "energy") drawRays(now);
        else if (props.mode === "film") drawWaves(now);
        else drawGalaxy(now);
        raf = requestAnimationFrame(draw);
      };
      raf = requestAnimationFrame(draw);
    }
  },
  { immediate: true },
);

const onResize = () => {
  for (const c of [rays.value, waves.value, galaxy.value]) if (c) fit(c);
};
onMounted(() => {
  addEventListener("resize", onResize);
});
onBeforeUnmount(() => {
  removeEventListener("resize", onResize);
});

const gridRef = ref<HTMLElement>();
/** energy/spectrum 的分批入场：IO 可用时才加 .pre（无观察器环境默认可见）。 */
watch(
  [gridRef, () => props.mode],
  async ([el, m]) => {
    if (!el || (m !== "energy" && m !== "spectrum")) return;
    await nextTick();
    if (typeof IntersectionObserver === "undefined") return;
    const cells = el.querySelectorAll(".wall-cell");
    const io = new IntersectionObserver(
      (es) =>
        es.forEach((e) => {
          if (e.isIntersecting) {
            e.target.classList.add("in");
            io.unobserve(e.target);
          }
        }),
      { root: el, rootMargin: "60px" },
    );
    cells.forEach((c) => c.classList.add("pre"));
    // 下一帧再加 pre 后的观察：保证过渡从隐藏态起步
    cells.forEach((c) => io.observe(c));
  },
  { flush: "post" },
);
const spectrumAlbums = computed(() => [...props.albums].sort((a, b) => hueOf(a) - hueOf(b)));
const SPECTRUM_BANDS = Array.from({ length: 12 }, (_, i) => i * 30);
</script>

<template>
  <div class="wall">
    <canvas v-if="mode === 'energy'" ref="rays" class="wall-rays"></canvas>
    <div class="wall-modes">
      <button
        v-for="m in MODES"
        :key="m.id"
        :class="{ on: mode === m.id }"
        @click="emit('mode', m.id)"
      >
        {{ m.label }}
      </button>
    </div>

    <!-- 网格 / 能量场 / 色谱：DOM 网格 -->
    <div
      v-if="mode === 'grid' || mode === 'energy' || mode === 'spectrum'"
      ref="gridRef"
      class="wall-grid"
      :class="mode"
    >
      <div v-if="mode === 'spectrum'" class="spectrum-bands" aria-hidden="true">
        <span
          v-for="b in SPECTRUM_BANDS"
          :key="b"
          :style="{ background: `hsl(${b} 60% 55%)` }"
        ></span>
      </div>
      <button
        v-for="a in mode === 'spectrum' ? spectrumAlbums : albums"
        :key="a.id"
        class="wall-cell"
        :class="{ playing: a.id === playingAlbumId }"
        :data-album="a.id"
        :style="mode !== 'grid' ? { '--glow': `hsl(${hueOf(a)} 70% 45%)` } : undefined"
        @click="emit('open', a)"
      >
        <span class="cov"><Artwork :path="a.artwork_path" :seed="a.title" /></span>
        <strong>{{ a.title }}</strong>
        <small>{{ a.artist || "未知艺人" }} · {{ a.tracks.length }} 首</small>
      </button>
      <div v-if="!albums.length" class="empty-state">
        <Icon name="disc" :size="40" />
        <h2>留一个位置，给你的音乐。</h2>
        <p>连接本地曲库，开始你的私人聆听空间。</p>
        <slot name="empty-action" />
      </div>
    </div>

    <!-- 地平线胶片带 -->
    <div v-else-if="mode === 'film'" class="wall-film">
      <canvas ref="waves" class="film-waves"></canvas>
      <div class="film-line"></div>
      <div
        ref="filmStrip"
        class="film-strip"
        @pointerdown="filmDown"
        @pointermove="filmMove"
        @pointerup="filmUp"
        @pointercancel="filmUp"
      >
        <button
          v-for="a in albums"
          :key="a.id"
          class="wall-cell"
          :class="{ playing: a.id === playingAlbumId }"
          :data-album="a.id"
          @click="emit('open', a)"
        >
          <span class="cov" :style="{ width: filmSize(a) + 'px', height: filmSize(a) + 'px' }">
            <Artwork :path="a.artwork_path" :seed="a.title" />
          </span>
          <small>{{ a.year || a.title }}</small>
        </button>
        <div v-if="!albums.length" class="empty-state">
          <Icon name="disc" :size="40" />
          <h2>海面平静。</h2>
          <p>连接本地曲库，让专辑在海平线上列队。</p>
          <slot name="empty-action" />
        </div>
      </div>
    </div>

    <!-- 螺旋星系 -->
    <div v-else-if="mode === 'galaxy'" class="wall-galaxy">
      <canvas
        ref="galaxy"
        @click="galaxyPick"
        @pointermove="galaxyMove"
        @pointerleave="galaxyHover = null"
      ></canvas>
      <div v-if="!albums.length" class="empty-state">
        <Icon name="disc" :size="40" />
        <h2>星系还未成形。</h2>
        <p>导入专辑越多，旋臂越壮观。</p>
        <slot name="empty-action" />
      </div>
      <div class="galaxy-hint">{{ GALAXY_HINT }}</div>
    </div>
  </div>
</template>

<style scoped>
.wall {
  position: relative;
}
.wall-modes {
  display: flex;
  gap: 8px;
  margin-bottom: 14px;
  flex-wrap: wrap;
}
.wall-modes button {
  height: 28px;
  padding: 0 13px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--raised) 70%, transparent);
  color: var(--muted);
  font-size: 11.5px;
  transition: all 160ms;
}
.wall-modes button:hover {
  color: var(--text);
}
.wall-modes button.on {
  border-color: var(--accent);
  color: var(--accent);
}

/* ── 网格 / 能量场 / 色谱 ── */
.wall-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(150px, 1fr));
  gap: 18px;
  align-content: start;
  max-height: calc(100vh - 210px);
  overflow: auto;
  padding: 4px 4px 40px;
}
.wall-cell {
  border: 0;
  padding: 0;
  background: none;
  color: inherit;
  text-align: left;
  cursor: pointer;
  position: relative;
}
.wall-cell .cov {
  display: block;
  width: 100%;
  aspect-ratio: 1;
  border-radius: 12px;
  overflow: hidden;
  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.35);
  position: relative;
}
.wall-cell .cov :deep(.artwork) {
  position: absolute;
  inset: 0;
}
.wall-cell strong {
  display: block;
  font-size: 13px;
  margin-top: 8px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.wall-cell small {
  color: var(--dim);
  font-size: 11px;
}
.energy .wall-cell::before {
  content: "";
  position: absolute;
  inset: -12px;
  border-radius: 22px;
  background: var(--glow);
  filter: blur(24px);
  opacity: 0.2;
  transition: opacity 0.4s;
  z-index: -1;
}
.energy .wall-cell:hover::before {
  opacity: 0.5;
}
.energy .wall-cell.playing::before {
  opacity: 0.62;
  animation: wall-pulse 2.4s ease-in-out infinite;
}
@keyframes wall-pulse {
  50% {
    opacity: 0.34;
  }
}
.energy .wall-cell.playing .cov {
  outline: 2px solid color-mix(in srgb, var(--accent) 70%, transparent);
  outline-offset: 3px;
}
.energy .wall-rays,
.wall > .wall-rays {
  position: fixed;
  inset: 0;
  width: 100%;
  height: 100%;
  pointer-events: none;
  z-index: 1;
}
.wall-grid.energy {
  position: relative;
}
.energy .wall-cell .cov,
.spectrum .wall-cell .cov {
  transition: transform 0.4s cubic-bezier(0.22, 1, 0.36, 1);
}
.energy .wall-cell:hover .cov {
  transform: translateY(-3px);
}
.spectrum .wall-cell .cov {
  outline: 1px solid color-mix(in srgb, var(--glow) 40%, transparent);
  outline-offset: -1px;
}
.wall-cell.pre {
  opacity: 0;
  transform: translateY(12px);
}
.wall-cell.pre.in {
  opacity: 1;
  transform: none;
  transition: opacity 0.45s ease, transform 0.45s cubic-bezier(0.22, 1, 0.36, 1);
}

/* ── 胶片带 ── */
.wall-film {
  position: relative;
  height: min(calc(100vh - 210px), 82vh);
  overflow: hidden;
  border-radius: 18px;
}
.film-waves {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
  pointer-events: none;
}
.film-line {
  position: absolute;
  left: 0;
  right: 0;
  top: 62%;
  height: 1px;
  background: linear-gradient(90deg, transparent, color-mix(in srgb, var(--accent) 50%, transparent), transparent);
  box-shadow: 0 0 16px color-mix(in srgb, var(--accent) 40%, transparent);
  pointer-events: none;
}
.film-strip {
  position: absolute;
  left: 0;
  right: 0;
  top: 12%;
  bottom: 38%;
  display: flex;
  align-items: flex-end;
  gap: 24px;
  padding: 0 40px;
  overflow-x: auto;
  overflow-y: hidden;
  scrollbar-width: none;
  cursor: grab;
}
.film-strip::-webkit-scrollbar {
  display: none;
}
.film-strip.grabbing {
  cursor: grabbing;
}
.film-strip .wall-cell {
  flex: 0 0 auto;
  transform-origin: bottom center;
}
.film-strip .cov {
  border-radius: 10px;
  box-shadow: 0 16px 36px rgba(0, 0, 0, 0.45);
}
.film-strip .wall-cell small {
  text-align: center;
  margin-top: 6px;
}
.film-strip .wall-cell.playing .cov {
  outline: 2px solid color-mix(in srgb, var(--accent) 75%, transparent);
  outline-offset: 3px;
}

/* ── 星系 ── */
.wall-galaxy {
  position: relative;
  height: min(calc(100vh - 210px), 82vh);
  overflow: hidden;
  border-radius: 18px;
}
.wall-galaxy canvas {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
}
.galaxy-hint {
  position: absolute;
  left: 20px;
  bottom: 14px;
  color: var(--dim);
  font-size: 11px;
  letter-spacing: 1px;
  pointer-events: none;
}

/* 空态沿用曲库语言 */
.empty-state {
  grid-column: 1 / -1;
  text-align: center;
  padding: 60px 0;
}
/* 色谱墙顶部色带：当前视野的色相地图 */
.spectrum-bands {
  position: sticky;
  top: 0;
  z-index: 2;
  grid-column: 1 / -1;
  height: 10px;
  display: flex;
  border-radius: 6px;
  overflow: hidden;
  margin-bottom: 12px;
  opacity: 0.85;
}
.spectrum-bands span {
  flex: 1;
}
</style>
