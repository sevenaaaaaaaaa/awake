<script setup lang="ts">
/**
 * 耳形的歌词抽屉：纯文本歌词（与经典「此刻」页同源），P0 回归项。
 * 同步歌词的逐行跟随留下一批——先把「看得见」补上。
 */
import { ref } from "vue";

const props = defineProps<{
  lyrics: string;
}>();
const emit = defineEmits<{
  close: [];
}>();
const box = ref<HTMLDivElement | null>(null);
</script>

<template>
  <div class="lwrap" @click.self="emit('close')">
    <aside class="lpanel" role="dialog" aria-label="歌词">
      <header class="lhead">
        <span class="leyebrow">歌词</span>
        <button class="lx" @click="emit('close')">收起 ✕</button>
      </header>
      <div ref="box" class="lbody">
        <pre>{{ lyrics }}</pre>
      </div>
    </aside>
  </div>
</template>

<style scoped>
.lwrap {
  position: fixed;
  inset: 0;
  z-index: 60;
  background: rgba(4, 5, 8, 0.4);
}
.lpanel {
  position: absolute;
  right: 0;
  top: 0;
  height: 100vh;
  width: 400px;
  background: color-mix(in srgb, var(--raised) 90%, transparent);
  backdrop-filter: blur(18px);
  -webkit-backdrop-filter: blur(18px);
  border-left: 1px solid var(--line);
  display: flex;
  flex-direction: column;
  padding: 20px 22px;
}
.lhead {
  display: flex;
  align-items: center;
  justify-content: space-between;
  margin-bottom: 14px;
}
.leyebrow {
  font-size: 10px;
  letter-spacing: 2px;
  color: var(--dim);
  font-family: var(--mono);
}
.lx {
  font-size: 11px;
  color: var(--muted);
  padding: 4px 8px;
  border-radius: 8px;
}
.lx:hover {
  color: var(--text);
  background: rgba(127, 136, 160, 0.14);
}
.lbody {
  flex: 1;
  overflow: auto;
}
.lbody pre {
  margin: 0;
  font-family: inherit;
  font-size: 14px;
  line-height: 2.1;
  color: var(--text);
  white-space: pre-wrap;
}
</style>
