<script setup lang="ts">
/**
 * 耳形的完整队列抽屉：队列里每一首都在（点一首放一首），当前曲高亮。
 * P0 回归项——耳形此前只有 3 个轨道节点。
 */
import Artwork from "./Artwork.vue";
import type { Track } from "./types";

const props = defineProps<{
  queue: Track[];
  queueIndex: number;
}>();
const emit = defineEmits<{
  close: [];
  play: [track: Track];
}>();
const fmt = (sec: number) => {
  const s = Math.max(0, Math.round(sec));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};
</script>

<template>
  <div class="qwrap" @click.self="emit('close')">
    <aside class="qpanel" role="dialog" aria-label="完整队列">
      <header class="qhead">
        <span class="qeyebrow">队列 · {{ queue.length }} 首</span>
        <button class="qx" @click="emit('close')">收起 ✕</button>
      </header>
      <div class="qlist">
        <button
          v-for="(t, i) in queue"
          :key="t.id + i"
          class="qrow"
          :class="{ current: i === queueIndex }"
          @click="emit('play', t)"
        >
          <span class="qno">{{ i === queueIndex ? "▶" : i + 1 }}</span>
          <Artwork :path="t.artwork_path" :seed="t.title" class="qart" />
          <span class="qmeta">
            <strong>{{ t.title }}</strong>
            <small>{{ t.artist }} · {{ fmt(t.duration) }}</small>
          </span>
          <span v-if="t.source_id === ''" class="qtag">网络</span>
        </button>
        <p v-if="!queue.length" class="qempty">队列为空——放一首，它就会出现在这里。</p>
      </div>
    </aside>
  </div>
</template>

<style scoped>
.qwrap {
  position: fixed;
  inset: 0;
  z-index: 60;
  background: rgba(4, 5, 8, 0.4);
}
.qpanel {
  position: absolute;
  right: 0;
  top: 0;
  height: 100vh;
  width: 420px;
  background: color-mix(in srgb, var(--raised) 90%, transparent);
  backdrop-filter: blur(18px);
  -webkit-backdrop-filter: blur(18px);
  border-left: 1px solid var(--line);
  display: flex;
  flex-direction: column;
  padding: 20px 18px;
}
.qhead {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 14px;
}
.qeyebrow {
  font-size: 10px;
  letter-spacing: 2px;
  color: var(--dim);
  font-family: var(--mono);
}
.qx {
  font-size: 11px;
  color: var(--muted);
  padding: 4px 8px;
  border-radius: 8px;
}
.qx:hover {
  color: var(--text);
  background: rgba(127, 136, 160, 0.14);
}
.qlist {
  flex: 1;
  overflow: auto;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.qrow {
  display: grid;
  grid-template-columns: 28px 42px minmax(0, 1fr) auto;
  align-items: center;
  gap: 12px;
  padding: 7px 10px;
  border-radius: 12px;
  text-align: left;
  transition: background 160ms;
}
.qrow:hover {
  background: rgba(127, 136, 160, 0.12);
}
.qrow.current {
  background: color-mix(in srgb, var(--accent) 14%, transparent);
}
.qno {
  font-family: var(--mono);
  font-size: 11px;
  color: var(--dim);
  text-align: center;
}
.qrow.current .qno {
  color: var(--accent);
}
.qrow :deep(.artwork) {
  width: 42px;
  height: 42px;
  border-radius: 9px;
}
.qmeta {
  min-width: 0;
}
.qmeta strong {
  display: block;
  font-size: 13.5px;
  font-weight: 600;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.qmeta small {
  font-size: 11.5px;
  color: var(--dim);
}
.qtag {
  font-size: 10px;
  color: var(--dim);
  border: 1px solid var(--line);
  border-radius: 6px;
  padding: 2px 6px;
}
.qempty {
  color: var(--dim);
  font-size: 12.5px;
  text-align: center;
  padding: 30px 0;
}
</style>
