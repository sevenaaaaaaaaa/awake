<script setup lang="ts">
/**
 * 耳形底部控制条（封面/地平线主题共用）：P0 回归都在这条线上——
 * 播放/上下曲、可拖进度、喜欢、音量、完整队列、歌词、声音实验室入口。
 * 函数一律向上 emit，App 负责接到 useAwake。
 */
import { computed, ref } from "vue";
import Artwork from "./Artwork.vue";

const props = defineProps<{
  title: string;
  artist: string;
  artworkPath: string | null;
  position: number;
  duration: number;
  playing: boolean;
  liked: boolean;
  volume: number;
  queueCount: number;
  hasLyrics: boolean;
}>();

const emit = defineEmits<{
  toggle: [];
  next: [];
  previous: [];
  seek: [frac: number];
  like: [];
  volume: [v: number];
  openQueue: [];
  openLyrics: [];
  openLab: [];
}>();

const fmt = (sec: number) => {
  const s = Math.max(0, Math.round(sec));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};
const label = computed(() => `${fmt(props.position)} / ${fmt(props.duration)}`);

// 进度拖动：按下即拖，松手落 seek。
const rail = ref<HTMLDivElement | null>(null);
const dragFrac = ref<number | null>(null);
function fracOf(e: PointerEvent): number {
  const r = rail.value!.getBoundingClientRect();
  return Math.max(0, Math.min(1, (e.clientX - r.left) / r.width));
}
function onDown(e: PointerEvent) {
  rail.value!.setPointerCapture(e.pointerId);
  dragFrac.value = fracOf(e);
}
function onMove(e: PointerEvent) {
  if (dragFrac.value !== null) dragFrac.value = fracOf(e);
}
function onUp(e: PointerEvent) {
  if (dragFrac.value === null) return;
  emit("seek", fracOf(e));
  dragFrac.value = null;
}
const shownFrac = computed(() =>
  dragFrac.value !== null
    ? dragFrac.value
    : props.duration > 0
      ? Math.min(1, props.position / props.duration)
      : 0,
);

function vol(e: Event) {
  emit("volume", Number((e.target as HTMLInputElement).value));
}
</script>

<template>
  <div class="bar">
    <div class="now">
      <Artwork :path="artworkPath" :seed="title" class="now-art" />
      <span class="now-t">
        <strong>{{ title }}</strong>
        <small>{{ artist }} · {{ label }}</small>
      </span>
    </div>
    <div class="transport">
      <button class="tbtn" aria-label="上一曲" @click="emit('previous')">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M6 5h2v14H6zM20 5v14l-11-7z"/></svg>
      </button>
      <button class="play" :aria-label="playing ? '暂停' : '播放'" @click="emit('toggle')">
        <svg v-if="playing" width="20" height="20" viewBox="0 0 24 24" fill="currentColor"><path d="M7 5h4v14H7zM13 5h4v14h-4z"/></svg>
        <svg v-else width="20" height="20" viewBox="0 0 24 24" fill="currentColor"><path d="M8 5l12 7-12 7z"/></svg>
      </button>
      <button class="tbtn" aria-label="下一曲" @click="emit('next')">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor"><path d="M16 5h2v14h-2zM4 5l11 7-11 7z"/></svg>
      </button>
    </div>
    <div class="side">
      <button
        class="ibtn"
        :class="{ liked }"
        :aria-label="liked ? '取消喜欢' : '喜欢'"
        @click="emit('like')"
      >
        <svg width="19" height="19" viewBox="0 0 24 24" :fill="liked ? 'currentColor' : 'none'" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"><path d="M12 20s-7-4.5-7-10a4 4 0 0 1 7-2.5A4 4 0 0 1 19 10c0 5.5-7 10-7 10z"/></svg>
      </button>
      <button class="ibtn" aria-label="完整队列" @click="emit('openQueue')">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M4 6h11M4 12h11M4 18h7"/><circle cx="18" cy="16" r="3"/><path d="M21 16V7l-4 1"/></svg>
      </button>
      <button class="ibtn" :disabled="!hasLyrics" aria-label="歌词" @click="emit('openLyrics')">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M5 5h14v10a3 3 0 0 1-3 3H8l-3 3z"/><path d="M9 9h6M9 12h4"/></svg>
      </button>
      <button class="ibtn" aria-label="声音实验室" @click="emit('openLab')">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M8 3v7l-5 9a2 2 0 0 0 1.8 3h14.4a2 2 0 0 0 1.8-3l-5-9V3"/><path d="M7 3h10"/></svg>
      </button>
      <input
        class="vol"
        type="range"
        min="0"
        max="1"
        step="0.01"
        :value="volume"
        aria-label="音量"
        @input="vol"
      />
    </div>
    <div class="progress" @pointerdown="onDown" @pointermove="onMove" @pointerup="onUp" @pointercancel="onUp" aria-label="播放进度">
      <div ref="rail" class="rail"></div>
      <div class="fill" :style="{ width: (shownFrac * 100).toFixed(1) + '%' }"></div>
      <div class="knob" :style="{ left: (shownFrac * 100).toFixed(1) + '%' }"></div>
      <span class="time">{{ label }}</span>
    </div>
  </div>
</template>

<style scoped>
.bar {
  position: fixed;
  left: 0;
  right: 0;
  bottom: 0;
  height: 92px;
  display: grid;
  grid-template-columns: minmax(300px, 1.1fr) auto minmax(300px, 1fr);
  align-items: center;
  padding: 0 40px;
  gap: 24px;
  z-index: 30;
  background: linear-gradient(transparent, color-mix(in srgb, var(--bg) 62%, transparent) 45%);
}
.now {
  display: flex;
  align-items: center;
  gap: 14px;
  min-width: 0;
}
.now :deep(.artwork) {
  width: 46px;
  height: 46px;
  border-radius: 11px;
  flex-shrink: 0;
  box-shadow: 0 6px 18px rgba(0, 0, 0, 0.35);
}
.now-t {
  min-width: 0;
}
.now-t strong {
  font-size: 14px;
  font-weight: 600;
  display: block;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.now-t small {
  font-size: 11px;
  color: var(--dim);
  font-family: var(--mono);
}
.transport {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 16px;
}
.tbtn {
  width: 42px;
  height: 42px;
  border-radius: 50%;
  display: grid;
  place-items: center;
  color: var(--muted);
  transition: all 160ms;
}
.tbtn:hover {
  color: var(--text);
  transform: scale(1.06);
}
.play {
  width: 56px;
  height: 56px;
  border-radius: 50%;
  background: var(--accent);
  color: var(--on-accent);
  display: grid;
  place-items: center;
  box-shadow: 0 8px 30px color-mix(in srgb, var(--accent) 45%, transparent);
  transition: transform 160ms, box-shadow 160ms;
}
.play:hover {
  transform: scale(1.05);
  box-shadow: 0 10px 40px color-mix(in srgb, var(--accent) 60%, transparent);
}
.side {
  display: flex;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
}
.ibtn {
  width: 36px;
  height: 36px;
  border-radius: 10px;
  display: grid;
  place-items: center;
  color: var(--muted);
  transition: all 160ms;
}
.ibtn:hover:not(:disabled) {
  color: var(--text);
  background: rgba(127, 136, 160, 0.14);
}
.ibtn:disabled {
  opacity: 0.35;
}
.ibtn.liked {
  color: var(--heart, #ff6d8a);
}
.vol {
  width: 110px;
  accent-color: var(--accent);
}
.progress {
  position: absolute;
  left: 40px;
  right: 40px;
  bottom: 10px;
  height: 20px;
  cursor: pointer;
  touch-action: none;
}
.progress .rail {
  position: absolute;
  top: 9px;
  left: 0;
  right: 0;
  height: 3px;
  border-radius: 2px;
  background: var(--line);
}
.progress .fill {
  position: absolute;
  top: 9px;
  left: 0;
  height: 3px;
  border-radius: 2px;
  background: var(--accent);
  box-shadow: 0 0 10px color-mix(in srgb, var(--accent) 70%, transparent);
}
.progress .knob {
  position: absolute;
  top: 6px;
  width: 9px;
  height: 9px;
  margin-left: -4px;
  border-radius: 50%;
  background: var(--accent);
  opacity: 0;
  transition: opacity 160ms;
}
.progress:hover .knob {
  opacity: 1;
}
.progress .time {
  position: absolute;
  right: 0;
  top: -14px;
  font-size: 10px;
  color: var(--dim);
  font-family: var(--mono);
}
</style>
