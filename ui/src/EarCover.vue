<script setup lang="ts">
/**
 * 沉浸舞台「唱片」视图：真实封面主色环境光 + 高质感唱片封面 + 32 段真实频谱条 + 克制排版。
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

const tint = ref(fallbackTint(false));
const bars = ref<number[]>(new Array(32).fill(0));
let raf = 0;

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

const ambientStyle = computed(() => ({
  "--stage-tint": tint.value,
}));

function frame() {
  const next = bars.value.slice();
  for (let i = 0; i < 32; i++) {
    const db = props.playing ? (props.levels[i] ?? -90) : -90;
    const target = Math.max(0, Math.min(1, (db + 58) / 52));
    const prev = next[i];
    next[i] = target > prev ? prev + (target - prev) * 0.45 : prev + (target - prev) * 0.18;
  }
  bars.value = next;
  raf = requestAnimationFrame(frame);
}

onMounted(() => {
  void refreshTint();
  raf = requestAnimationFrame(frame);
});

onBeforeUnmount(() => {
  if (raf) cancelAnimationFrame(raf);
});
</script>

<template>
  <div class="cover-stage" :style="ambientStyle">
    <div class="ambience" :class="{ breathing: playing }" aria-hidden="true" />

    <div class="layout">
      <div class="visual-col">
        <div class="cover-card" :class="{ playing }">
          <Artwork
            v-if="now?.artwork_path"
            :path="now.artwork_path"
            :seed="now.title"
            large
            class="cover-art"
          />
          <div v-else class="vinyl-placeholder">
            <div class="vinyl-disc"><i /></div>
          </div>
        </div>

        <div class="spectrum-rail" aria-hidden="true">
          <span
            v-for="(v, i) in bars"
            :key="i"
            class="spec-bar"
            :style="{
              transform: `scaleY(${(0.08 + v * 0.92).toFixed(3)})`,
              opacity: (0.28 + v * 0.68).toFixed(2),
            }"
          />
        </div>
      </div>

      <div class="meta-col">
        <div class="status-pill">
          <span class="status-dot" :class="{ on: playing }" />
          <span>{{ busy ? "正在微调声音…" : now ? (source === "song" ? "已记住这首歌的曲线" : "当前链路曲线") : "准备就绪" }}</span>
          <span v-if="headphone" class="status-sep">·</span>
          <span v-if="headphone">{{ headphone }}</span>
        </div>

        <h1 class="track-title">{{ now?.title || "挑一首歌开始" }}</h1>

        <p v-if="now" class="track-sub">
          <strong>{{ now.artist }}</strong>
          <template v-if="now.album"> · {{ now.album }}</template>
          <template v-if="now.year"> · {{ now.year }}</template>
        </p>

        <p class="sound-note">
          {{ now ? (summary || "平直曲线：原声直出。") : "点下方「随便放一首」，或返回曲库选择专辑。" }}
        </p>

        <div v-if="now" class="quick-chips">
          <button
            v-for="c in CHIPS"
            :key="c.label"
            class="tune-chip"
            :disabled="busy"
            @click="emit('say', c.phrase)"
          >
            {{ c.label }}
          </button>
        </div>

        <div v-if="picks.length" class="up-next">
          <div class="up-next-label">接下来</div>
          <div class="up-next-list">
            <button
              v-for="p in picks.slice(0, 3)"
              :key="p.id"
              class="next-row"
              @click="emit('pick', p)"
            >
              <span class="next-main">
                <strong>{{ p.title }}</strong>
                <small>{{ p.sub }}</small>
              </span>
              <span class="next-why">{{ p.why }}</span>
            </button>
          </div>
        </div>
      </div>
    </div>
  </div>
</template>

<style scoped>
.cover-stage {
  position: fixed;
  inset: 0;
  background: var(--bg);
  color: var(--text);
  overflow: hidden;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 72px clamp(28px, 6vw, 88px) 104px;
}

.ambience {
  position: absolute;
  inset: -12%;
  pointer-events: none;
  background:
    radial-gradient(
      circle at 28% 44%,
      rgba(var(--stage-tint), 0.22) 0%,
      rgba(var(--stage-tint), 0.06) 38%,
      transparent 68%
    ),
    radial-gradient(
      circle at 78% 72%,
      rgba(var(--stage-tint), 0.11) 0%,
      transparent 52%
    );
  transition: background 600ms ease, opacity 600ms ease;
}

.ambience.breathing {
  animation: gentle-breathe 11s ease-in-out infinite alternate;
}

@keyframes gentle-breathe {
  from {
    transform: scale(1);
    opacity: 0.88;
  }
  to {
    transform: scale(1.04);
    opacity: 1;
  }
}

.layout {
  position: relative;
  z-index: 2;
  width: min(1080px, 100%);
  display: grid;
  grid-template-columns: minmax(260px, 420px) minmax(280px, 1fr);
  gap: clamp(32px, 5vw, 76px);
  align-items: center;
}

.visual-col {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 20px;
}

.cover-card {
  width: min(44vh, 396px, 100%);
  aspect-ratio: 1;
  border-radius: 18px;
  overflow: hidden;
  position: relative;
  background: var(--surface);
  border: 1px solid color-mix(in srgb, var(--line) 80%, transparent);
  box-shadow:
    0 24px 64px rgba(0, 0, 0, 0.36),
    0 4px 16px rgba(0, 0, 0, 0.18);
  transition: transform 420ms cubic-bezier(0.22, 1, 0.36, 1);
}

.cover-card.playing {
  transform: scale(1.012);
}

.cover-card :deep(.artwork) {
  position: absolute;
  inset: 0;
  border-radius: 0;
}

.cover-card :deep(.artwork img) {
  width: 100%;
  height: 100%;
  object-fit: cover;
}

.vinyl-placeholder {
  position: absolute;
  inset: 0;
  display: grid;
  place-items: center;
  background: radial-gradient(circle at 30% 25%, var(--raised), var(--surface));
}

.vinyl-disc {
  width: 68%;
  height: 68%;
  border-radius: 50%;
  position: relative;
  background:
    repeating-radial-gradient(circle at 50%, rgba(255, 255, 255, 0.08) 0 1px, transparent 1px 6px),
    radial-gradient(circle at 50%, var(--raised) 0 14%, #14161b 14% 100%);
  box-shadow: inset 0 0 28px rgba(0, 0, 0, 0.45);
}

.vinyl-disc i {
  position: absolute;
  inset: 0;
  margin: auto;
  width: 10px;
  height: 10px;
  border-radius: 50%;
  background: var(--accent);
}

.spectrum-rail {
  width: min(44vh, 396px, 100%);
  height: 30px;
  display: grid;
  grid-template-columns: repeat(32, 1fr);
  align-items: end;
  gap: 4px;
  padding: 0 6px;
}

.spec-bar {
  display: block;
  width: 100%;
  height: 100%;
  border-radius: 999px;
  background: rgba(var(--stage-tint), 0.92);
  transform-origin: bottom center;
  will-change: transform, opacity;
}

.meta-col {
  display: flex;
  flex-direction: column;
  gap: 14px;
  min-width: 0;
}

.status-pill {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  font-size: 12px;
  color: var(--muted);
  letter-spacing: 0.02em;
}

.status-dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: var(--muted);
  opacity: 0.5;
}

.status-dot.on {
  background: var(--accent);
  opacity: 1;
}

.status-sep {
  opacity: 0.45;
}

.track-title {
  margin: 0;
  font-size: clamp(28px, 3.6vw, 44px);
  font-weight: 600;
  line-height: 1.15;
  letter-spacing: -0.025em;
  color: var(--text);
  overflow-wrap: anywhere;
}

.track-sub {
  margin: 0;
  font-size: 15px;
  color: var(--muted);
  line-height: 1.45;
}

.track-sub strong {
  color: var(--text);
  font-weight: 500;
}

.sound-note {
  margin: 2px 0 0;
  font-size: 13.5px;
  line-height: 1.6;
  color: var(--muted);
  max-width: 46ch;
}

.quick-chips {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-top: 4px;
}

.tune-chip {
  height: 32px;
  padding: 0 14px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--surface) 78%, transparent);
  color: var(--text);
  font-size: 12.5px;
  transition: border-color 160ms, background 160ms;
}

.tune-chip:hover:not(:disabled) {
  border-color: var(--accent);
  background: color-mix(in srgb, var(--accent) 12%, var(--surface));
}

.tune-chip:disabled {
  opacity: 0.5;
}

.up-next {
  margin-top: 10px;
  padding-top: 14px;
  border-top: 1px solid color-mix(in srgb, var(--line) 65%, transparent);
}

.up-next-label {
  font-size: 11px;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--muted);
  margin-bottom: 8px;
}

.up-next-list {
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.next-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 8px 10px;
  margin: 0 -10px;
  border-radius: 10px;
  border: none;
  background: transparent;
  text-align: left;
  color: var(--text);
  transition: background 150ms;
}

.next-row:hover {
  background: color-mix(in srgb, var(--raised) 70%, transparent);
}

.next-main {
  display: flex;
  flex-direction: column;
  min-width: 0;
}

.next-main strong {
  font-size: 13.5px;
  font-weight: 500;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.next-main small {
  font-size: 12px;
  color: var(--muted);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.next-why {
  font-size: 11.5px;
  color: var(--muted);
  white-space: nowrap;
  flex-shrink: 0;
}

@media (max-width: 820px) {
  .layout {
    grid-template-columns: 1fr;
    gap: 24px;
    text-align: center;
  }
  .meta-col {
    align-items: center;
  }
  .up-next {
    width: 100%;
    text-align: left;
  }
}
</style>
