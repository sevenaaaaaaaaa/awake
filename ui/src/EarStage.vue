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
  /** 打开「音乐来源」管理页（导航坞）。 */
  openSources: [];
  /** 随便放一首：推荐 → 曲目（跳过测试音）→ 没有曲目才引导添加来源。 */
  playSomething: [];
}>();

const THEMES: Array<{ id: EarTheme; label: string }> = [
  { id: "cover", label: "唱片" },
  { id: "horizon", label: "声波" },
  { id: "spiral", label: "调音螺旋" },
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
  <!-- 沉浸舞台顶栏：左返回主壳，中三段视图切换，右声音/搭子两个轻动作。 -->
  <header class="stage-topbar" role="navigation" aria-label="沉浸舞台导航">
    <button class="back-btn" title="返回曲库与主界面 (Esc / L)" @click="emit('goList')">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M15 18l-6-6 6-6"/></svg>
      <span>返回</span>
    </button>

    <div class="mode-switch">
      <button
        v-for="t in THEMES"
        :key="t.id"
        :class="{ on: theme === t.id }"
        @click="emit('update:theme', t.id)"
      >
        {{ t.label }}
      </button>
    </div>

    <div class="top-actions">
      <button class="top-btn" @click="emit('update:sheet', true)">声音</button>
      <button class="top-btn" :disabled="curating" @click="emit('curate')">
        {{ curating ? "选曲中…" : "搭子" }}
      </button>
    </div>
  </header>

  <div v-if="!now" class="empty-actions" :class="{ low: theme !== 'spiral' }">
    <button class="ea primary" @click="emit('playSomething')">
      <span class="ea-play">▶</span>随便放一首
    </button>
    <button class="ea" @click="emit('openLibrary')">打开曲库</button>
    <button class="ea" @click="emit('openSources')">添加音乐</button>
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

  <!-- 声音层与搭子按钮曾按主题各挂一份（0.9.55 起由导航坞统一承载，三主题一致） -->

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
.stage-topbar {
  position: fixed;
  top: 0;
  left: 0;
  right: 0;
  height: 60px;
  padding: 12px 24px 0 84px; /* 避开 macOS 窗口红绿灯 */
  display: grid;
  grid-template-columns: 1fr auto 1fr;
  align-items: center;
  z-index: 26;
  pointer-events: none;
}

:global(:root[data-platform="windows"]) .stage-topbar {
  padding-left: 24px;
}

.back-btn,
.mode-switch,
.top-actions {
  pointer-events: auto;
}

.back-btn {
  justify-self: start;
  height: 32px;
  padding: 0 12px 0 8px;
  border-radius: 999px;
  border: 1px solid color-mix(in srgb, var(--line) 80%, transparent);
  background: color-mix(in srgb, var(--surface) 72%, transparent);
  backdrop-filter: blur(12px);
  color: var(--muted);
  font-size: 12.5px;
  display: inline-flex;
  align-items: center;
  gap: 4px;
  transition: color 150ms, border-color 150ms;
}

.back-btn:hover {
  color: var(--text);
  border-color: var(--accent);
}

.mode-switch {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  padding: 3px;
  border-radius: 999px;
  border: 1px solid color-mix(in srgb, var(--line) 80%, transparent);
  background: color-mix(in srgb, var(--surface) 72%, transparent);
  backdrop-filter: blur(12px);
}

.mode-switch button {
  height: 26px;
  padding: 0 13px;
  border-radius: 999px;
  border: none;
  background: transparent;
  color: var(--muted);
  font-size: 12px;
  transition: all 150ms;
  white-space: nowrap;
}

.mode-switch button:hover {
  color: var(--text);
}

.mode-switch button.on {
  background: var(--raised);
  color: var(--text);
  font-weight: 500;
}

.top-actions {
  justify-self: end;
  display: inline-flex;
  align-items: center;
  gap: 8px;
}

.top-btn {
  height: 32px;
  padding: 0 13px;
  border-radius: 999px;
  border: 1px solid color-mix(in srgb, var(--line) 80%, transparent);
  background: color-mix(in srgb, var(--surface) 72%, transparent);
  backdrop-filter: blur(12px);
  color: var(--muted);
  font-size: 12px;
  transition: color 150ms, border-color 150ms;
}

.top-btn:hover:not(:disabled) {
  color: var(--text);
  border-color: var(--accent);
}

.top-btn:disabled {
  opacity: 0.5;
}

.empty-actions {
  position: fixed;
  left: 50%;
  transform: translateX(-50%);
  bottom: 36px;
  display: flex;
  gap: 10px;
  z-index: 26;
}
.empty-actions.low {
  bottom: 98px;
}
.ea {
  height: 38px;
  padding: 0 18px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--surface) 82%, transparent);
  backdrop-filter: blur(12px);
  color: var(--muted);
  font-size: 13px;
  display: inline-flex;
  align-items: center;
  gap: 8px;
  transition: all 160ms;
}
.ea:hover {
  border-color: var(--accent);
  color: var(--text);
}
.ea.primary {
  border-color: color-mix(in srgb, var(--accent) 60%, transparent);
  color: var(--text);
}
.ea-play {
  font-size: 10px;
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
