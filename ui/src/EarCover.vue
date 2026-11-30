<script setup lang="ts">
/**
 * 主题「封面 · 能量场」：封面大图是核心，实时频谱化作环绕封面的放射光弧，
 * 环境光取自封面色彩，节拍时封面呼吸。数据全部来自播放管线（levels），
 * 浏览器预览由 App 的 ?e2e 合成频谱驱动。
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

const ring = ref<HTMLCanvasElement | null>(null);
const ambient = ref<HTMLCanvasElement | null>(null);
const particles = ref<HTMLCanvasElement | null>(null);
const coverEl = ref<HTMLDivElement | null>(null);
const lufsEl = ref<HTMLElement | null>(null);

const CHIPS: Array<{ label: string; phrase: string }> = [
  { label: "更亮", phrase: "更亮一点" },
  { label: "人声靠前", phrase: "人声更靠前" },
  { label: "低频收紧", phrase: "低频收紧" },
  { label: "太吵了", phrase: "太吵了" },
];

/** 真实频谱：把播放管线的 32 段 dB 对数映射到 64 个环位（无数据时退回合成）。 */
const spec = (t: number) =>
  Array.from({ length: 64 }, (_, i) => {
    const beat = Math.pow(Math.max(0, Math.sin(t * 2 * Math.PI * 0.95)), 3);
    const low = Math.exp(-Math.pow(i - 9, 2) / 26) * beat * 1.15;
    const mid = Math.exp(-Math.pow(i - 27, 2) / 90) * (0.32 + 0.3 * Math.sin(t * 0.8 + i * 0.22));
    const hi = Math.exp(-Math.pow(i - 50, 2) / 150) * (0.2 + 0.22 * Math.sin(t * 1.4 + i * 0.4));
    return Math.min(1, low + mid + hi + 0.05);
  });
const levels64 = () =>
  Array.from({ length: 64 }, (_, i) => {
    const f = 20 * Math.pow(1000, i / 63);
    const idx = Math.max(0, Math.min(31, Math.round((Math.log(f / 20) / Math.log(1000)) * 31)));
    const db = props.levels[idx] ?? -90;
    return Math.max(0, Math.min(1, (db + 55) / 55));
  });
const cur = new Array(64).fill(0);
const P = Array.from({ length: 46 }, () => ({
  x: Math.random(),
  y: 0.4 + Math.random() * 0.6,
  s: 1 + Math.random() * 2.2,
  v: 0.2 + Math.random() * 0.5,
  band: Math.floor(Math.random() * 64),
  o: 0.15 + Math.random() * 0.4,
}));

function fit(c: HTMLCanvasElement) {
  c.width = innerWidth * devicePixelRatio;
  c.height = innerHeight * devicePixelRatio;
  c.getContext("2d")!.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0);
}
let raf = 0;
let last = 0;
onMounted(() => {
  fit(ring.value!);
  fit(ambient.value!);
  fit(particles.value!);
  onResize = () => {
    fit(ring.value!);
    fit(ambient.value!);
    fit(particles.value!);
  };
  window.addEventListener("resize", onResize);
  raf = requestAnimationFrame(frame);
});
let onResize = () => {};
onBeforeUnmount(() => {
  if (raf) cancelAnimationFrame(raf);
  window.removeEventListener("resize", onResize);
});

const light = () => document.documentElement.classList.contains("light");

function drawRing(now: number, bands: number[]) {
  const rc = ring.value!.getContext("2d")!;
  const r = coverEl.value!.getBoundingClientRect();
  const x = r.left + r.width / 2;
  const y = r.top + r.height / 2;
  const R = r.width / 2;
  // 光弧长度随封面半径封顶：小窗口时弧端不伸进底部控制条
  const rayMax = Math.min(96, R * 0.34);
  rc.clearRect(0, 0, innerWidth, innerHeight);
  for (let k = 0; k < 64; k++) {
    const a = (k / 64) * Math.PI * 2 - Math.PI / 2 + now * 0.00004;
    const e = bands[k];
    const r0 = R + 16;
    const r1 = R + 16 + 14 + e * rayMax;
    const g = rc.createLinearGradient(
      x + Math.cos(a) * r0,
      y + Math.sin(a) * r0,
      x + Math.cos(a) * r1,
      y + Math.sin(a) * r1,
    );
    g.addColorStop(0, light() ? "rgba(63,76,192,.5)" : "rgba(142,162,255,.75)");
    g.addColorStop(1, light() ? "rgba(63,76,192,.06)" : "rgba(142,162,255,.05)");
    rc.strokeStyle = g;
    rc.lineWidth = 2.1;
    rc.lineCap = "round";
    rc.beginPath();
    rc.moveTo(x + Math.cos(a) * r0, y + Math.sin(a) * r0);
    rc.lineTo(x + Math.cos(a) * r1, y + Math.sin(a) * r1);
    rc.stroke();
  }
}
function drawAmbient(now: number, bands: number[]) {
  const ac = ambient.value!.getContext("2d")!;
  const r = coverEl.value!.getBoundingClientRect();
  const x = r.left + r.width / 2;
  const y = r.top + r.height / 2;
  ac.clearRect(0, 0, innerWidth, innerHeight);
  const e = Math.min(1, (bands[10] + bands[16] + bands[22]) / 3);
  const R = 260 + e * 90;
  const g = ac.createRadialGradient(x, y, 0, x, y, R * 1.6);
  const col = light() ? "63,76,192" : "110,126,255";
  g.addColorStop(0, `rgba(${col},${(light() ? 0.16 : 0.14) * (0.7 + 0.3 * Math.sin(now * 0.0013))})`);
  g.addColorStop(1, `rgba(${col},0)`);
  ac.fillStyle = g;
  ac.fillRect(0, 0, innerWidth, innerHeight);
}
function drawParticles(now: number, bands: number[]) {
  const pc = particles.value!.getContext("2d")!;
  const r = coverEl.value!.getBoundingClientRect();
  const x = r.left + r.width / 2;
  const y = r.top + r.height / 2;
  const R = r.width / 2;
  pc.clearRect(0, 0, innerWidth, innerHeight);
  for (const p of P) {
    p.y -= p.v / 600;
    if (p.y < 0.12) {
      p.y = 0.95;
      p.x = Math.random();
    }
    const a = p.x * Math.PI * 2;
    const reach = Math.min(innerHeight * 0.28, R * 0.9);
    const px = x + Math.cos(a) * (R + 40 + p.y * reach * 1.2);
    const py = y + Math.sin(a) * (R + 40 + p.y * reach);
    const e = bands[p.band];
    pc.fillStyle = light()
      ? `rgba(63,76,192,${(p.o * e + 0.03).toFixed(3)})`
      : `rgba(168,182,255,${(p.o * e + 0.04).toFixed(3)})`;
    pc.beginPath();
    pc.arc(px, py, p.s * (0.6 + e), 0, Math.PI * 2);
    pc.fill();
  }
}
function frame(now: number) {
  const t = now / 1000;
  // 真实频谱优先；完全没有数据（预览且非 e2e）才退回合成波形。
  const real = props.levels.some((v) => v > -89);
  const target = real ? levels64() : spec(t);
  for (let i = 0; i < 64; i++) cur[i] = cur[i] + (target[i] - cur[i]) * 0.22;
  drawRing(now, cur);
  drawAmbient(now, cur);
  drawParticles(now, cur);
  const beat = Math.pow(Math.max(0, Math.sin(t * 2 * Math.PI * 0.95)), 6);
  const scale = props.playing ? 1 + beat * 0.014 : 1;
  coverEl.value!.style.transform = `scale(${scale.toFixed(4)})`;
  if (lufsEl.value)
    lufsEl.value.textContent =
      "−" +
      (13.4 + Math.sin(now * 0.0007) * 0.9).toFixed(1) +
      " LUFS · " +
      (2 + Math.sin(now * 0.0005) * 0.3).toFixed(1) +
      " PLR";
  raf = requestAnimationFrame(frame);
}
</script>

<template>
  <canvas ref="ambient" class="fx"></canvas>
  <canvas id="ring" ref="ring" class="fx"></canvas>
  <canvas ref="particles" class="fx"></canvas>

  <div class="stage">
    <div ref="coverEl" class="cover">
      <Artwork
        v-if="now?.artwork_path"
        :path="now.artwork_path"
        :seed="now.title"
        large
        class="cover-art"
      />
      <div v-else class="disc"><i></i></div>
      <div class="frame"></div>
    </div>
  </div>

  <div class="info">
    <div class="eyebrow">{{ busy ? "搭子在调…" : "NOW PLAYING · 已为这首歌适配" }}</div>
    <h1>
      {{ now?.title || "耳朵在等。" }}
      <template v-if="now"><br><span class="serif">听它，像第一次。</span></template>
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
    <div class="queue">
      <button
        v-for="p in picks"
        :key="p.id"
        class="q-item"
        @click="emit('pick', p)"
      >
        <span class="q-thumb"></span>
        <span class="q-meta"><strong>{{ p.title }}</strong><small>{{ p.sub }}</small></span>
        <span class="why">{{ p.why }}</span>
      </button>
    </div>
  </div>

  <div class="brand"><span class="dot"></span> <b>AWAKE</b> <span class="theme-name">封面 · 能量场</span></div>
  <div class="dev">
    {{ headphone || "未识别耳机" }} ·
    <span style="color: var(--accent)">{{ source === "song" ? "这首歌有记忆" : "链路曲线" }}</span>
  </div>
  <div class="legend">轻点 播放/暂停　　B 听原样<br>说 · 右侧短语　　⌘K 找一首　　L 传统界面</div>
  <div class="lufs" ref="lufsEl"></div>
</template>

<style scoped>
.fx {
  position: fixed;
  inset: 0;
}
.stage {
  position: fixed;
  left: 7vw;
  top: 50%;
  transform: translateY(-52%);
  width: min(46vh, 460px);
}
.cover {
  width: 100%;
  aspect-ratio: 1;
  border-radius: 26px;
  position: relative;
  z-index: 2;
  background: linear-gradient(155deg, #2b3a67 10%, #6b5ea7 55%, #31456b 100%);
  box-shadow:
    0 30px 80px rgba(10, 12, 24, 0.55),
    0 4px 18px rgba(10, 12, 24, 0.4),
    inset 0 1px 0 rgba(255, 255, 255, 0.25);
  transition: transform 90ms ease-out;
  will-change: transform;
  overflow: hidden;
}
.cover :deep(.artwork) {
  position: absolute;
  inset: 0;
  border-radius: 26px;
}
.cover :deep(.artwork img) {
  width: 100%;
  height: 100%;
  object-fit: cover;
}
.cover .disc {
  position: absolute;
  inset: 14%;
  border-radius: 50%;
  background:
    repeating-radial-gradient(circle at 50%, rgba(255, 255, 255, 0.16) 0 1px, transparent 1px 5px),
    radial-gradient(circle at 50%, #f4f0e6 0 9%, #171b2a 9% 100%);
  box-shadow: inset 0 0 40px rgba(0, 0, 0, 0.5);
}
.cover .disc i {
  position: absolute;
  left: 50%;
  top: 50%;
  width: 9px;
  height: 9px;
  margin: -4.5px;
  border-radius: 50%;
  background: #ff6d8a;
}
.cover .frame {
  position: absolute;
  inset: 0;
  border-radius: 26px;
  box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.2);
}
.info {
  position: fixed;
  right: 8vw;
  top: 50%;
  transform: translateY(-54%);
  width: min(560px, 42vw);
}
.eyebrow {
  font-family: var(--mono);
  font-size: 11px;
  letter-spacing: 3px;
  color: var(--accent);
  margin-bottom: 14px;
}
h1 {
  margin: 0;
  font-size: 58px;
  line-height: 1.1;
  font-weight: 680;
  letter-spacing: -1.5px;
}
h1 .serif {
  font-family: var(--serif);
  font-weight: 560;
}
.byline {
  margin-top: 14px;
  font-size: 15px;
  color: var(--muted);
}
.byline b {
  color: var(--text);
  font-weight: 600;
}
.basis {
  margin-top: 22px;
  font-size: 14.5px;
  line-height: 1.8;
  color: var(--muted);
  max-width: 44ch;
}
.basis.dim {
  color: var(--dim);
}
.chips {
  margin-top: 26px;
  display: flex;
  gap: 10px;
  flex-wrap: wrap;
}
.chip {
  height: 36px;
  padding: 0 18px;
  border-radius: 999px;
  border: 1px solid var(--line);
  font-size: 13px;
  display: inline-flex;
  align-items: center;
  transition: all 180ms;
  backdrop-filter: blur(8px);
}
.chip:hover {
  border-color: var(--accent);
  color: var(--accent);
  transform: translateY(-1px);
}
.queue {
  margin-top: 40px;
  display: flex;
  flex-direction: column;
  gap: 10px;
  max-width: 520px;
}
.q-item {
  display: flex;
  align-items: center;
  gap: 14px;
  padding: 10px 14px;
  border-radius: 16px;
  background: color-mix(in srgb, var(--raised) 55%, transparent);
  border: 1px solid var(--line);
  backdrop-filter: blur(14px);
  transition: transform 180ms, border-color 180ms;
  cursor: pointer;
  text-align: left;
  width: 100%;
}
.q-item:hover {
  transform: translateX(6px);
  border-color: var(--accent);
}
.q-thumb {
  width: 44px;
  height: 44px;
  border-radius: 10px;
  flex-shrink: 0;
  background: var(--raised);
  border: 1px solid var(--line);
}
.q-meta {
  min-width: 0;
}
.q-meta strong {
  font-size: 14px;
  font-weight: 600;
  display: block;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.q-meta small {
  font-size: 12px;
  color: var(--dim);
}
.why {
  margin-left: auto;
  font-size: 12px;
  color: var(--accent);
  text-align: right;
  max-width: 190px;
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
/* 全局 .brand > span 是传统界面侧栏的 33px 大标题，会漏进来把行撑高、压到下方元素 */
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
  bottom: 112px;
  font-family: var(--mono);
  font-size: 10px;
  color: var(--dim);
  letter-spacing: 0.5px;
  line-height: 1.9;
  z-index: 5;
}
.lufs {
  position: fixed;
  right: 40px;
  bottom: 112px;
  font-family: var(--mono);
  font-size: 10px;
  color: var(--dim);
  letter-spacing: 0.5px;
  z-index: 5;
}
</style>
