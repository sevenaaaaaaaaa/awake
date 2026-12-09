<script setup lang="ts">
/**
 * 沉浸舞台「声波」视图：真实封面主色 + 三层平滑频谱波浪 + 居中克制排版。
 */
import { computed, onBeforeUnmount, onMounted, ref, watch } from "vue";
import Artwork from "./Artwork.vue";
import { artUrl } from "./bridge";
import { extractArtworkTint, fallbackTint } from "./artworkColor";
import type { EarPick, Track } from "./types";

const props = defineProps<{
  now: Track | null;
  levels: number[];
  playing: boolean;
  picks: EarPick[];
  summary: string;
  busy: boolean;
  source: string;
  headphone: string;
}>();

const emit = defineEmits<{
  say: [text: string];
  pick: [pick: EarPick];
}>();

const CHIPS: Array<{ label: string; phrase: string }> = [
  { label: "更亮", phrase: "更亮一点" },
  { label: "人声靠前", phrase: "人声更靠前" },
  { label: "低频收紧", phrase: "低频收紧" },
  { label: "柔和一点", phrase: "柔和一点" },
];

const wave = ref<HTMLCanvasElement | null>(null);
const tint = ref(fallbackTint(false));
const layers = [
  { alpha: 0.28, scale: 1.0, offset: 0, cur: new Array(64).fill(0) },
  { alpha: 0.17, scale: 0.72, offset: 1.4, cur: new Array(64).fill(0) },
  { alpha: 0.09, scale: 0.45, offset: 2.9, cur: new Array(64).fill(0) },
];

function isLight() {
  return document.documentElement.classList.contains("light");
}

async function refreshTint() {
  const src = props.now?.artwork_path ? artUrl(props.now.artwork_path) : null;
  tint.value = await extractArtworkTint(src, isLight());
}

watch(() => props.now?.artwork_path, () => {
  void refreshTint();
});

const stageStyle = computed(() => ({
  "--stage-tint": tint.value,
}));

function fit(c: HTMLCanvasElement) {
  c.width = innerWidth * devicePixelRatio;
  c.height = innerHeight * devicePixelRatio;
  c.getContext("2d")!.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
}

let raf = 0;
const onResize = () => {
  if (wave.value) fit(wave.value);
};

function levels64(): number[] {
  return Array.from({ length: 64 }, (_, i) => {
    if (!props.playing) return 0;
    const idx = Math.min(31, Math.floor((i / 64) * 32));
    const db = props.levels[idx] ?? -90;
    return Math.max(0, Math.min(1, (db + 58) / 52));
  });
}

function drawWave(now: number) {
  const c = wave.value;
  if (!c) return;
  const ctx = c.getContext("2d");
  if (!ctx) return;
  const t = now / 1000;
  const w = innerWidth;
  const h = innerHeight;
  const baseY = h * 0.68;

  ctx.clearRect(0, 0, w, h);
  const target = levels64();
  const rgb = tint.value;

  for (const L of layers) {
    for (let i = 0; i < 64; i++) {
      const ripple = props.playing ? 0.02 * Math.sin(t * 1.4 + i * 0.25 + L.offset) : 0;
      const v = Math.max(0, target[i] * L.scale + ripple);
      L.cur[i] += (v - L.cur[i]) * 0.16;
    }

    ctx.beginPath();
    ctx.moveTo(0, h);
    ctx.lineTo(0, baseY);
    for (let i = 0; i < 64; i++) {
      const x = (i / 63) * w;
      const y = baseY - L.cur[i] * Math.min(180, h * 0.24);
      if (i === 0) {
        ctx.lineTo(x, y);
      } else {
        const px = ((i - 1) / 63) * w;
        const py = baseY - L.cur[i - 1] * Math.min(180, h * 0.24);
        ctx.quadraticCurveTo(px, py, (px + x) / 2, (py + y) / 2);
      }
    }
    ctx.lineTo(w, baseY);
    ctx.lineTo(w, h);
    ctx.closePath();

    const grad = ctx.createLinearGradient(0, baseY - 180, 0, h);
    grad.addColorStop(0, `rgba(${rgb}, ${L.alpha})`);
    grad.addColorStop(0.65, `rgba(${rgb}, ${(L.alpha * 0.35).toFixed(3)})`);
    grad.addColorStop(1, `rgba(${rgb}, 0)`);
    ctx.fillStyle = grad;
    ctx.fill();
  }

  // 极细基线
  ctx.beginPath();
  ctx.moveTo(0, baseY);
  ctx.lineTo(w, baseY);
  ctx.strokeStyle = `rgba(${rgb}, 0.24)`;
  ctx.lineWidth = 1;
  ctx.stroke();

  raf = requestAnimationFrame(drawWave);
}

onMounted(() => {
  void refreshTint();
  if (wave.value) fit(wave.value);
  window.addEventListener("resize", onResize);
  raf = requestAnimationFrame(drawWave);
});

onBeforeUnmount(() => {
  if (raf) cancelAnimationFrame(raf);
  window.removeEventListener("resize", onResize);
});
</script>

<template>
  <div class="horizon-stage" :style="stageStyle">
    <canvas ref="wave" class="wave-canvas" aria-hidden="true" />

    <div class="center-stack">
      <div class="disc-badge">
        <Artwork
          v-if="now?.artwork_path"
          :path="now.artwork_path"
          :seed="now.title"
          large
          class="disc-art"
        />
        <div v-else class="disc-fallback" />
      </div>

      <h1 class="h-title">{{ now?.title || "挑一首歌开始" }}</h1>
      <p v-if="now" class="h-sub">
        {{ now.artist }}<template v-if="now.album"> · {{ now.album }}</template>
      </p>
      <p class="h-note">
        {{ now ? (summary || "平直曲线：原声直出。") : "点下方「随便放一首」，或返回曲库。" }}
      </p>

      <div v-if="now" class="h-chips">
        <button
          v-for="c in CHIPS"
          :key="c.label"
          class="h-chip"
          :disabled="busy"
          @click="emit('say', c.phrase)"
        >
          {{ c.label }}
        </button>
      </div>
    </div>
  </div>
</template>

<style scoped>
.horizon-stage {
  position: fixed;
  inset: 0;
  background: var(--bg);
  color: var(--text);
  overflow: hidden;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 72px 28px 110px;
}

.wave-canvas {
  position: fixed;
  inset: 0;
  pointer-events: none;
}

.center-stack {
  position: relative;
  z-index: 2;
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
  max-width: 680px;
  gap: 12px;
  margin-bottom: 6vh;
}

.disc-badge {
  width: 120px;
  height: 120px;
  border-radius: 50%;
  overflow: hidden;
  border: 1px solid color-mix(in srgb, var(--line) 80%, transparent);
  box-shadow: 0 16px 40px rgba(0, 0, 0, 0.32);
  margin-bottom: 8px;
}

.disc-badge :deep(.artwork) {
  width: 100%;
  height: 100%;
  border-radius: 50%;
}

.disc-badge :deep(.artwork img) {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.disc-fallback {
  width: 100%;
  height: 100%;
  background: radial-gradient(circle at 35% 30%, var(--raised), var(--surface));
}

.h-title {
  margin: 0;
  font-size: clamp(28px, 4vw, 48px);
  font-weight: 600;
  letter-spacing: -0.025em;
  line-height: 1.15;
}

.h-sub {
  margin: 0;
  font-size: 15px;
  color: var(--muted);
}

.h-note {
  margin: 0;
  font-size: 13px;
  color: var(--muted);
  opacity: 0.85;
}

.h-chips {
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: 8px;
  margin-top: 8px;
}

.h-chip {
  height: 32px;
  padding: 0 14px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--surface) 72%, transparent);
  backdrop-filter: blur(10px);
  color: var(--text);
  font-size: 12.5px;
  transition: border-color 160ms;
}

.h-chip:hover:not(:disabled) {
  border-color: var(--accent);
}
</style>
