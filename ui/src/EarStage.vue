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
  <!--
    导航坞：三主题统一、顶部居中、永远可见。0.9.55 之前主题切换和曲库入口
    散在角落、螺旋主题甚至没有曲库入口——用户点哪儿都只会碰到搜索框。
    现在所有显性入口长在这一排胶囊上：主题 · 声音 · 搭子 · 曲库 · 来源 · 传统。
  -->
  <div class="dock" role="navigation" aria-label="耳形导航">
    <div class="dock-group">
      <button
        v-for="t in THEMES"
        :key="t.id"
        :class="{ on: theme === t.id }"
        @click="emit('update:theme', t.id)"
      >
        {{ t.label }}
      </button>
    </div>
    <span class="dock-sep" />
    <button class="dock-btn" @click="emit('update:sheet', true)">声音</button>
    <button class="dock-btn" :disabled="curating" @click="emit('curate')">
      {{ curating ? "搭子在选…" : "搭子" }}
    </button>
    <button class="dock-btn" @click="emit('openLibrary')">曲库</button>
    <button class="dock-btn" @click="emit('openSources')">来源</button>
    <button class="dock-btn" title="传统界面（快捷键 L）" @click="emit('goList')">传统</button>
  </div>

  <!--
    空态动作条：没有在放的歌时，把「真的能点」的三个动作摆在明处——
    随便放一首 / 打开曲库 / 添加音乐。点击屏幕其他位置不再炸出搜索框。
  -->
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
/* 顶部导航坞：所有主题共用，一排胶囊说明「你在哪儿、能去哪儿」。 */
.dock {
  position: fixed;
  top: 18px;
  left: 50%;
  transform: translateX(-50%);
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 5px 8px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--raised) 62%, transparent);
  backdrop-filter: blur(14px);
  z-index: 26;
  flex-wrap: wrap;
  justify-content: center;
  max-width: min(92vw, 760px);
}
.dock-group {
  display: flex;
  gap: 4px;
}
.dock button {
  height: 27px;
  padding: 0 12px;
  border-radius: 999px;
  border: 1px solid transparent;
  background: none;
  color: var(--muted);
  font-size: 11.5px;
  transition: all 160ms;
  white-space: nowrap;
}
.dock button:hover {
  color: var(--text);
}
.dock-group button.on {
  border-color: var(--accent);
  color: var(--accent);
}
.dock-sep {
  width: 1px;
  height: 16px;
  background: var(--line);
  margin: 0 2px;
}

/* 空态动作条：三个真实按钮，替代「点哪儿都弹搜索框」的旧行为。 */
.empty-actions {
  position: fixed;
  left: 50%;
  transform: translateX(-50%);
  bottom: 36px;
  display: flex;
  gap: 12px;
  z-index: 26;
}
.empty-actions.low {
  bottom: 108px; /* 封面/地平线有 EarBar，抬高避让 */
}
.ea {
  height: 42px;
  padding: 0 22px;
  border-radius: 999px;
  border: 1px solid var(--line);
  background: color-mix(in srgb, var(--raised) 66%, transparent);
  backdrop-filter: blur(14px);
  color: var(--muted);
  font-size: 13px;
  display: inline-flex;
  align-items: center;
  gap: 9px;
  transition: all 180ms;
}
.ea:hover {
  border-color: var(--accent);
  color: var(--text);
}
.ea.primary {
  border-color: color-mix(in srgb, var(--accent) 62%, transparent);
  color: var(--accent);
}
.ea.primary:hover {
  box-shadow: 0 6px 26px color-mix(in srgb, var(--accent) 32%, transparent);
}
.ea-play {
  font-size: 11px;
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
