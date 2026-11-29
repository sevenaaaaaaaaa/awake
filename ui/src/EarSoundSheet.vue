<script setup lang="ts">
/**
 * 声音层（耳形通用抽屉）：预设 / 这首歌的记忆 / 旧纹 / 精确微调。
 * 螺旋、封面、地平线三个主题共用——调音能力与视觉主题解耦。
 */
import { EQ_FREQS, freqLabel } from "./earShape";

const props = defineProps<{
  gains: number[];
  source: string;
  headphone: string;
  staleHint: string;
  ghosts: Array<{ gains: number[]; label: string }>;
}>();
const emit = defineEmits<{
  close: [];
  preset: [kind: "flat" | "warm" | "vocal" | "soft"];
  remember: [];
  forget: [];
  ghost: [index: number];
  band: [index: number, gain: number];
  bandEnd: [];
}>();

function bandStep(i: number, d: number) {
  const g = Math.max(-12, Math.min(12, props.gains[i] + d));
  emit("band", i, Number(g.toFixed(1)));
  emit("bandEnd");
}
</script>

<template>
  <aside class="sheet">
    <header class="sheet-head">
      <span class="sheet-eyebrow">声音 · 这只耳朵</span>
      <button class="sheet-x" @click="emit('close')">收起 ✕</button>
    </header>
    <section class="sheet-sec">
      <div class="sheet-label">输出</div>
      <div class="sheet-line">{{ headphone || "未识别耳机" }}</div>
      <div class="sheet-line dim">
        {{ source === "song" ? "这首歌有记忆" : "链路曲线" }}
        <template v-if="staleHint"> · {{ staleHint }}</template>
      </div>
    </section>
    <section class="sheet-sec">
      <div class="sheet-label">预设</div>
      <div class="sheet-presets">
        <button @click="emit('preset', 'flat')">平直</button>
        <button @click="emit('preset', 'warm')">温暖</button>
        <button @click="emit('preset', 'vocal')">人声</button>
        <button @click="emit('preset', 'soft')">柔和</button>
      </div>
    </section>
    <section class="sheet-sec">
      <div class="sheet-label">这首歌</div>
      <div class="sheet-presets">
        <button @click="emit('remember')">记住这首歌</button>
        <button @click="emit('forget')">忘掉这条</button>
      </div>
      <div class="sheet-line dim">记忆会叠上你的先验；换耳机后要重新记一次。</div>
    </section>
    <section v-if="ghosts.length" class="sheet-sec">
      <div class="sheet-label">旧纹路 · 本次会话（点一条套用）</div>
      <div class="sheet-presets">
        <button v-for="(g, i) in ghosts" :key="i" @click="emit('ghost', i)">
          {{ g.label }}
        </button>
      </div>
    </section>
    <section class="sheet-sec sheet-precise">
      <div class="sheet-label">精确 · 每按一次 ±0.5 dB</div>
      <div class="band-rows">
        <div v-for="(f, i) in EQ_FREQS" :key="f" class="band-row">
          <span class="band-f">{{ freqLabel(f) }}</span>
          <button class="band-b" @click="bandStep(i, -0.5)">−</button>
          <span class="band-v">{{ (gains[i] ?? 0).toFixed(1) }}</span>
          <button class="band-b" @click="bandStep(i, 0.5)">+</button>
        </div>
      </div>
    </section>
    <footer class="sheet-foot">
      <button class="sheet-link" @click="emit('close')">收起</button>
    </footer>
  </aside>
</template>

<style scoped>
.sheet {
  position: fixed;
  right: 0;
  top: 0;
  height: 100vh;
  width: 400px;
  background: color-mix(in srgb, var(--raised) 88%, transparent);
  backdrop-filter: blur(18px);
  -webkit-backdrop-filter: blur(18px);
  border-left: 1px solid var(--line);
  padding: 20px 22px 16px;
  overflow: auto;
  z-index: 40;
}
.sheet-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 14px;
}
.sheet-eyebrow {
  font-size: 10px;
  letter-spacing: 2px;
  color: var(--dim);
  font-family: var(--mono);
}
.sheet-x {
  font-size: 11px;
  color: var(--muted);
  padding: 4px 8px;
  border-radius: 8px;
}
.sheet-x:hover {
  color: var(--text);
  background: rgba(127, 136, 160, 0.14);
}
.sheet-sec {
  border-top: 1px solid var(--line);
  padding: 14px 0;
  display: grid;
  gap: 10px;
}
.sheet-label {
  font-size: 10px;
  letter-spacing: 1.6px;
  color: var(--dim);
  font-family: var(--mono);
}
.sheet-line {
  font-size: 13px;
  color: var(--text);
}
.sheet-line.dim {
  font-size: 11.5px;
  color: var(--dim);
  line-height: 1.7;
}
.sheet-presets {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
.sheet-presets button {
  height: 32px;
  padding: 0 14px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: var(--surface);
  color: var(--text);
  font-size: 12.5px;
  transition: border-color 180ms, background 180ms;
}
.sheet-presets button:hover {
  border-color: var(--accent);
  background: color-mix(in srgb, var(--accent) 13%, transparent);
}
.sheet-precise .band-rows {
  display: grid;
  gap: 2px;
  max-height: 300px;
  overflow: auto;
}
.band-row {
  display: grid;
  grid-template-columns: 46px 26px 46px 26px;
  gap: 8px;
  align-items: center;
  height: 27px;
}
.band-f {
  font-size: 10.5px;
  color: var(--muted);
  font-family: var(--mono);
}
.band-v {
  font-size: 11px;
  color: var(--text);
  font-family: var(--mono);
  text-align: center;
}
.band-b {
  height: 22px;
  border-radius: 7px;
  border: 1px solid var(--line);
  background: var(--surface);
  color: var(--text);
  font-size: 12px;
  line-height: 1;
}
.band-b:hover {
  border-color: var(--accent);
}
.sheet-foot {
  border-top: 1px solid var(--line);
  padding-top: 12px;
  margin-top: 6px;
}
.sheet-link {
  font-size: 12px;
  color: var(--muted);
  padding: 4px 8px;
  border-radius: 8px;
}
.sheet-link:hover {
  color: var(--text);
  background: rgba(127, 136, 160, 0.14);
}
</style>
