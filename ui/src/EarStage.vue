<script setup lang="ts">
/**
 * 耳形主题壳：封面 / 地平线 / 螺旋（调音师视图）三个主题，switcher 常驻右上。
 * 螺旋的全部 props/emits 在这里透传；封面与地平线共享 EarBar（P0 控制条）、
 * EarSoundSheet（声音层）、队列与歌词抽屉。
 */
import { computed, ref } from "vue";
import EarView from "./EarView.vue";
import EarCover from "./EarCover.vue";
import EarHorizon from "./EarHorizon.vue";
import EarBar from "./EarBar.vue";
import EarQueue from "./EarQueue.vue";
import EarLyrics from "./EarLyrics.vue";
import EarSoundSheet from "./EarSoundSheet.vue";
import type { EarPick, Track } from "./types";

export type EarTheme = "cover" | "horizon" | "spiral";

const props = defineProps<{
  theme: EarTheme;
  busy: boolean;
  playing: boolean;
  levels: number[];
  picks: EarPick[];
  source: string;
  headphone: string;
  prior: string;
  summary: string;
  staleHint: string;
  now: Track | null;
  track: { title: string; artist: string } | null;
  position: number;
  duration: number;
  liked: boolean;
  volume: number;
  lyrics: string;
  queue: Track[];
  queueIndex: number;
  /** 螺旋（调音师视图）专用： */
  gains: number[];
  bypassed: boolean;
  ask: boolean;
  sheet: boolean;
  ghosts: Array<{ gains: number[]; label: string }>;
  curating: boolean;
}>();

const emit = defineEmits<{
  "update:theme": [t: EarTheme];
  hold: [];
  release: [heldMs: number];
  vote: [answer: "adapted" | "raw"];
  band: [index: number, gain: number];
  bandEnd: [];
  say: [text: string];
  pick: [pick: EarPick];
  goList: [];
  wake: [];
  toggle: [];
  preset: [kind: "flat" | "warm" | "vocal" | "soft"];
  remember: [];
  forget: [];
  "update:sheet": [v: boolean];
  ghost: [index: number];
  curate: [];
  seek: [frac: number];
  volume: [v: number];
  like: [];
  next: [];
  previous: [];
  queuePlay: [track: Track];
  openLab: [];
  openLibrary: [];
}>();

const THEMES: Array<{ id: EarTheme; label: string }> = [
  { id: "cover", label: "封面" },
  { id: "horizon", label: "地平线" },
  { id: "spiral", label: "螺旋" },
];

// ── 螺旋透传 ──
const spiralProps = computed(() => ({
  gains: props.gains,
  bypassed: props.bypassed,
  ask: props.ask,
  busy: props.busy,
  track: props.track,
  position: props.position,
  duration: props.duration,
  picks: props.picks,
  source: props.source,
  headphone: props.headphone,
  prior: props.prior,
  summary: props.summary,
  staleHint: props.staleHint,
  sheet: props.sheet,
  playing: props.playing,
  levels: props.levels,
  ghosts: props.ghosts,
  curating: props.curating,
}));
const spiralOn = {
  hold: () => emit("hold"),
  release: (h: number) => emit("release", h),
  vote: (a: "adapted" | "raw") => emit("vote", a),
  band: (i: number, g: number) => emit("band", i, g),
  bandEnd: () => emit("bandEnd"),
  say: (t: string) => emit("say", t),
  pick: (p: EarPick) => emit("pick", p),
  goList: () => emit("goList"),
  wake: () => emit("wake"),
  toggle: () => emit("toggle"),
  preset: (k: "flat" | "warm" | "vocal" | "soft") => emit("preset", k),
  remember: () => emit("remember"),
  forget: () => emit("forget"),
  "update:sheet": (v: boolean) => emit("update:sheet", v),
  ghost: (i: number) => emit("ghost", i),
  curate: () => emit("curate"),
};

// ── 抽屉与按钮 ──
const queueOpen = ref(false);
const lyricsOpen = ref(false);
</script>

<template>
  <!-- 主题切换器：三主题常驻右上（在 声音/搭子 按钮之下） -->
  <div class="themes">
    <button
      v-for="t in THEMES"
      :key="t.id"
      :class="{ on: theme === t.id }"
      @click="emit('update:theme', t.id)"
    >
      {{ t.label }}
    </button>
  </div>

  <EarCover
    v-if="theme === 'cover'"
    :now="now"
    :levels="levels"
    :playing="playing"
    :picks="picks"
    :summary="summary"
    :busy="busy"
    :source="source"
    :headphone="headphone"
    @say="(t) => emit('say', t)"
    @pick="(p) => emit('pick', p)"
  />
  <EarHorizon
    v-else-if="theme === 'horizon'"
    :now="now"
    :levels="levels"
    :playing="playing"
    :picks="picks"
    :summary="summary"
    :busy="busy"
    :source="source"
    :headphone="headphone"
    @say="(t) => emit('say', t)"
    @pick="(p) => emit('pick', p)"
  />
  <EarView v-else v-bind="spiralProps" v-on="spiralOn" />

  <!-- 声音层：三个主题共用（螺旋内部自己也开；这里服务封面/地平线） -->
  <transition name="sheet">
    <EarSoundSheet
      v-if="theme !== 'spiral' && sheet"
      :gains="gains"
      :source="source"
      :headphone="headphone"
      :stale-hint="staleHint"
      :ghosts="ghosts"
      @close="emit('update:sheet', false)"
      @preset="(k) => emit('preset', k)"
      @remember="emit('remember')"
      @forget="emit('forget')"
      @ghost="(i) => emit('ghost', i)"
      @band="(i, g) => emit('band', i, g)"
      @band-end="emit('bandEnd')"
    />
  </transition>

  <!-- 声音 / 搭子 按钮：封面与地平线的入口（螺旋自己有） -->
  <template v-if="theme !== 'spiral' && !sheet">
    <button class="stage-btn" @click="emit('update:sheet', true)">声音</button>
    <button class="stage-btn curate" :disabled="curating" @click="emit('curate')">
      {{ curating ? "搭子在选…" : "搭子选曲" }}
    </button>
    <button class="stage-btn library" @click="emit('openLibrary')">曲库</button>
  </template>

  <EarBar
    v-if="theme !== 'spiral'"
    :title="now?.title || ''"
    :artist="now?.artist || ''"
    :artwork-path="now?.artwork_path ?? null"
    :position="position"
    :duration="duration"
    :playing="playing"
    :liked="liked"
    :volume="volume"
    :queue-count="queue.length"
    :has-lyrics="Boolean(lyrics)"
    @toggle="emit('toggle')"
    @next="emit('next')"
    @previous="emit('previous')"
    @seek="(f) => emit('seek', f)"
    @like="emit('like')"
    @volume="(v) => emit('volume', v)"
    @open-queue="queueOpen = true"
    @open-lyrics="lyricsOpen = true"
    @open-lab="emit('openLab')"
  />

  <EarQueue
    v-if="queueOpen"
    :queue="queue"
    :queue-index="queueIndex"
    @close="queueOpen = false"
    @play="(t) => emit('queuePlay', t)"
  />
  <EarLyrics v-if="lyricsOpen" :lyrics="lyrics" @close="lyricsOpen = false" />
</template>

<style scoped>
.themes {
  position: fixed;
  right: 28px;
  top: 170px;
  display: flex;
  gap: 6px;
  z-index: 25;
}
.themes button {
  height: 28px;
  padding: 0 12px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--raised) 60%, transparent);
  color: var(--dim);
  font-size: 11.5px;
  transition: all 160ms;
}
.themes button:hover {
  color: var(--text);
}
.themes button.on {
  border-color: var(--accent);
  color: var(--accent);
}
.stage-btn {
  position: fixed;
  right: 28px;
  height: 30px;
  padding: 0 14px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--raised) 60%, transparent);
  color: var(--muted);
  font-size: 12px;
  transition: all 160ms;
  z-index: 25;
}
.stage-btn:first-of-type {
  top: 62px;
}
.stage-btn.curate {
  top: 98px;
}
.stage-btn.library {
  top: 134px;
}
.stage-btn:hover:not(:disabled) {
  border-color: var(--accent);
  color: var(--text);
}
.stage-btn:disabled {
  opacity: 0.6;
}
</style>

<style>
/* 声音层与抽屉的开合动画（三主题共用） */
.sheet-enter-active,
.sheet-leave-active {
  transition: transform 260ms cubic-bezier(0.22, 1, 0.36, 1);
}
.sheet-enter-from,
.sheet-leave-to {
  transform: translateX(100%);
}
</style>
