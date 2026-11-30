<script setup lang="ts">
/**
 * 主题「声波地平线」：全宽三层声波山峦（实时频谱驱动），封面化作沉入海面的圆日，
 * 节拍在地平线闪光。氛围最强、信息密度最低的控制主题。
 */
import { onBeforeUnmount, onMounted, ref } from "vue";
import Artwork from "./Artwork.vue";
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

const wave = ref<HTMLCanvasElement | null>(null);
const stars = ref<HTMLCanvasElement | null>(null);
const sun = ref<HTMLDivElement | null>(null);
const horizonFl = ref<HTMLDivElement | null>(null);

const CHIPS: Array<{ label: string; phrase: string }> = [
  { label: "更亮", phrase: "更亮一点" },
  { label: "人声靠前", phrase: "人声更靠前" },
  { label: "低频收紧", phrase: "低频收紧" },
  { label: "太吵了", phrase: "太吵了" },
];

const spec = (t: number) =>
  Array.from({ length: 96 }, (_, i) => {
    const beat = Math.pow(Math.max(0, Math.sin(t * 2 * Math.PI * 0.95)), 3);
    const low = Math.exp(-Math.pow(i - 14, 2) / 50) * beat * 1.2;
    const mid = Math.exp(-Math.pow(i - 40, 2) / 130) * (0.3 + 0.3 * Math.sin(t * 0.8 + i * 0.15));
    const hi = Math.exp(-Math.pow(i - 72, 2) / 210) * (0.18 + 0.2 * Math.sin(t * 1.5 + i * 0.3));
    return Math.min(1, low + mid + hi + 0.05);
  });
/** 真实频谱：播放管线的 32 段 dB 对数映射到 96 个波形位（无数据时退回合成）。 */
const levels96 = () =>
  Array.from({ length: 96 }, (_, i) => {
    const f = 20 * Math.pow(1000, i / 95);
    const idx = Math.max(0, Math.min(31, Math.round((Math.log(f / 20) / Math.log(1000)) * 31)));
    const db = props.levels[idx] ?? -90;
    return Math.max(0.05, Math.min(1, (db + 55) / 55));
  });
const layers = [3, 2, 1].map((p) => ({ p, cur: new Array(96).fill(0) }));
const S = Array.from({ length: 70 }, () => ({
  x: Math.random(),
  y: Math.random() * 0.5,
  s: 0.5 + Math.random() * 1.6,
  o: 0.1 + Math.random() * 0.5,
  tw: Math.random() * 6,
}));
const lerp = (a: number, b: number, u: number) => a + (b - a) * u;
const horizonY = () => innerHeight * 0.62;

function fit(c: HTMLCanvasElement) {
  c.width = innerWidth * devicePixelRatio;
  c.height = innerHeight * devicePixelRatio;
  c.getContext("2d")!.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
}
let raf = 0;
let onResize = () => {
  fit(wave.value!);
  fit(stars.value!);
};
onMounted(() => {
  fit(wave.value!);
  fit(stars.value!);
  window.addEventListener("resize", onResize);
  raf = requestAnimationFrame(frame);
});
onBeforeUnmount(() => {
  if (raf) cancelAnimationFrame(raf);
  window.removeEventListener("resize", onResize);
});

function drawStars(now: number) {
  const sc = stars.value!.getContext("2d")!;
  sc.clearRect(0, 0, innerWidth, innerHeight);
  const light = document.documentElement.classList.contains("light");
  for (const s of S) {
    const tw = 0.6 + 0.4 * Math.sin(now * 0.001 * s.tw + s.x * 20);
    sc.fillStyle = light
      ? `rgba(61,75,196,${(s.o * tw * 0.5).toFixed(3)})`
      : `rgba(210,220,255,${(s.o * tw).toFixed(3)})`;
    sc.beginPath();
    sc.arc(s.x * innerWidth, s.y * horizonY(), s.s, 0, Math.PI * 2);
    sc.fill();
  }
}
function drawWave(now: number) {
  const t = now / 1000;
  const wc = wave.value!.getContext("2d")!;
  wc.clearRect(0, 0, innerWidth, innerHeight);
  const light = document.documentElement.classList.contains("light");
  const hy = horizonY();
  const beat = Math.pow(Math.max(0, Math.sin(t * 2 * Math.PI * 0.95)), 4);
  sun.value!.style.transform = `scale(${(1 + beat * 0.02).toFixed(4)})`;
  if (horizonFl.value) horizonFl.value.style.opacity = String(0.7 + beat * 0.3);
  for (const L of layers) {
    // 真实频谱优先；无数据（预览且非 e2e）才退回合成。每层加一点错相呼吸，不至于死板。
    const real = props.levels.some((v) => v > -89);
    const base = real ? levels96() : spec(t + L.p * 1.7);
    const target = base.map(
      (v, i) => Math.min(1, v * (0.88 + 0.12 * Math.sin(t * 1.1 + i * 0.2 + L.p)) + 0.03 * L.p),
    );
    for (let i = 0; i < 96; i++) L.cur[i] = lerp(L.cur[i], target[i], 0.18);
    const amp = (light ? 130 : 170) * (L.p === 1 ? 1 : L.p === 2 ? 0.72 : 0.45);
    wc.beginPath();
    wc.moveTo(0, hy);
    for (let i = 0; i < 96; i++) {
      const x = (i / 95) * innerWidth;
      const y = hy + L.cur[i] * amp + Math.sin(t * 0.9 + i * 0.12 + L.p) * 4;
      wc.lineTo(x, y);
    }
    wc.lineTo(innerWidth, hy);
    const alpha = light ? [0.34, 0.22, 0.13][L.p - 1] : [0.4, 0.28, 0.16][L.p - 1];
    const g = wc.createLinearGradient(0, hy, 0, hy + amp);
    g.addColorStop(0, light ? `rgba(61,75,196,${alpha + 0.15})` : `rgba(159,180,255,${alpha + 0.12})`);
    g.addColorStop(1, light ? "rgba(61,75,196,0)" : "rgba(90,110,220,0)");
    wc.fillStyle = g;
    wc.fill();
    wc.strokeStyle = light
      ? `rgba(61,75,196,${alpha + 0.25})`
      : `rgba(159,180,255,${alpha + 0.2})`;
    wc.lineWidth = 1.2;
    wc.stroke();
  }
}
function frame(now: number) {
  drawStars(now);
  drawWave(now);
  raf = requestAnimationFrame(frame);
}
</script>

<template>
  <canvas ref="wave" class="fx"></canvas>
  <canvas ref="stars" class="fx"></canvas>
  <div ref="horizonFl" class="horizon"></div>
  <div class="sunwrap">
    <div ref="sun" class="sun">
      <Artwork
        v-if="now?.artwork_path"
        :path="now.artwork_path"
        :seed="now.title"
        large
        class="sun-art"
      />
      <div class="cap">SIDE A · 33 RPM</div>
    </div>
  </div>

  <div class="copy">
    <div class="eyebrow">{{ busy ? "搭子在调…" : "NOW PLAYING · 已为这首歌适配" }}</div>
    <h1>
      {{ now?.title || "海面平静。" }}
      <template v-if="now"><br><span class="serif">让它替你呼吸。</span></template>
    </h1>
    <div class="byline" v-if="now">
      <b>{{ now.artist }}</b> · 《{{ now.album }}》{{ now.year ? " · " + now.year : "" }}
    </div>
    <div class="basis" v-if="now">{{ summary || "平直曲线：这首歌没有做任何适配。" }}</div>
    <div class="basis dim" v-else>点下方「随便放一首」，或从上方「曲库」挑一张专辑。</div>
    <div class="chips" v-if="now">
      <button v-for="c in CHIPS" :key="c.label" class="chip" @click="emit('say', c.phrase)">
        {{ c.label }}
      </button>
    </div>
  </div>

  <div class="brand"><span class="dot"></span> <b>AWAKE</b> <span class="theme-name">声波地平线</span></div>
  <div class="dev">
    {{ headphone || "未识别耳机" }} ·
    <span style="color: var(--accent)">{{ source === "song" ? "这首歌有记忆" : "链路曲线" }}</span>
  </div>
  <div class="legend">轻点 播放/暂停　　B 听原样<br>⌘K 找一首　　L 传统界面</div>
  <div class="queue">
    <button v-for="p in picks" :key="p.id" class="q" @click="emit('pick', p)">
      <b>{{ p.title }}</b> {{ p.sub }} <i>{{ p.why }}</i>
    </button>
  </div>
</template>

<style scoped>
.fx {
  position: fixed;
  inset: 0;
}
.horizon {
  position: fixed;
  left: 0;
  right: 0;
  top: 62%;
  height: 2px;
  background: linear-gradient(
    90deg,
    transparent,
    color-mix(in srgb, var(--accent) 55%, transparent),
    transparent
  );
  box-shadow: 0 0 24px color-mix(in srgb, var(--accent) 45%, transparent);
  z-index: 2;
}
.sunwrap {
  position: fixed;
  /* 偏右下沉：58% 让开左侧文案区（1280 宽以下 copy 与日面不再交叠） */
  left: 58%;
  top: 62%;
  width: 0;
  height: 0;
  z-index: 3;
}
.sun {
  position: absolute;
  width: min(30vh, 300px);
  height: min(30vh, 300px);
  margin: calc(min(30vh, 300px) / -2) 0 0 calc(min(30vh, 300px) / -2);
  border-radius: 50%;
  overflow: hidden;
  background: linear-gradient(160deg, #31436f 5%, #7a5aa8 50%, #d08a6e 100%);
  box-shadow:
    0 0 90px color-mix(in srgb, var(--accent2, #ffd28f) 35%, transparent),
    inset 0 0 60px rgba(0, 0, 0, 0.35),
    0 20px 60px rgba(0, 0, 0, 0.4);
  transition: transform 90ms ease-out;
  will-change: transform;
}
.sun :deep(.artwork) {
  position: absolute;
  inset: 0;
  border-radius: 50%;
}
.sun :deep(.artwork img) {
  width: 100%;
  height: 100%;
  object-fit: cover;
}
.sun .cap {
  position: absolute;
  left: 0;
  right: 0;
  top: 54%;
  text-align: center;
  font-size: 12px;
  letter-spacing: 4px;
  color: rgba(255, 255, 255, 0.85);
  font-family: var(--mono);
  text-shadow: 0 1px 8px rgba(0, 0, 0, 0.4);
}
.copy {
  position: fixed;
  left: 7vw;
  top: 9vh;
  max-width: min(620px, 44vw);
  z-index: 4;
}
.eyebrow {
  font-family: var(--mono);
  font-size: 11px;
  letter-spacing: 3px;
  color: var(--accent);
  margin-bottom: 16px;
}
h1 {
  margin: 0;
  font-size: 72px;
  line-height: 1.06;
  font-weight: 690;
  letter-spacing: -2px;
}
h1 .serif {
  font-family: var(--serif);
  font-weight: 560;
}
.byline {
  margin-top: 18px;
  font-size: 16px;
  color: var(--muted);
}
.byline b {
  color: var(--text);
  font-weight: 600;
}
.basis {
  margin-top: 26px;
  font-size: 15px;
  line-height: 1.85;
  color: var(--muted);
  max-width: 46ch;
}
.basis.dim {
  color: var(--dim);
}
.chips {
  margin-top: 30px;
  display: flex;
  gap: 10px;
  flex-wrap: wrap;
}
.chip {
  height: 38px;
  padding: 0 19px;
  border-radius: 999px;
  border: 1px solid var(--line);
  font-size: 13.5px;
  display: inline-flex;
  align-items: center;
  transition: all 180ms;
  backdrop-filter: blur(10px);
}
.chip:hover {
  border-color: var(--accent);
  color: var(--accent);
  transform: translateY(-1px);
}
.brand {
  position: fixed;
  left: 40px;
  top: 30px;
  display: flex;
  align-items: center;
  gap: 12px;
  font-family: var(--mono);
  font-size: 11px;
  letter-spacing: 3px;
  color: var(--dim);
  z-index: 5;
}
.brand b {
  color: var(--text);
  font-weight: 600;
}
/* 全局 .brand > span 是传统界面侧栏的 33px 大标题，会漏进来把行撑高、压到下方 copy */
.brand .theme-name {
  font-size: 11px;
  font-weight: 500;
  letter-spacing: 3px;
  color: var(--dim);
}
.brand .dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  background: var(--accent);
  box-shadow: 0 0 12px var(--accent);
}
.dev {
  position: fixed;
  right: 40px;
  top: 30px;
  font-size: 12px;
  color: var(--muted);
  z-index: 5;
}
.legend {
  position: fixed;
  left: 40px;
  bottom: 108px;
  font-family: var(--mono);
  font-size: 10px;
  color: var(--dim);
  letter-spacing: 0.5px;
  line-height: 1.9;
  z-index: 5;
}
.queue {
  position: fixed;
  right: 40px;
  bottom: 108px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  align-items: flex-end;
  z-index: 5;
}
.q {
  font-size: 12px;
  color: var(--muted);
  padding: 7px 14px;
  border-radius: 999px;
  border: 1px solid var(--line);
  backdrop-filter: blur(10px);
  transition: all 180ms;
  cursor: pointer;
}
.q:hover {
  color: var(--text);
  border-color: var(--accent);
}
.q b {
  color: var(--text);
  font-weight: 600;
}
.q i {
  font-style: normal;
  color: var(--accent);
  margin-left: 8px;
  font-family: var(--mono);
  font-size: 10.5px;
}
</style>
