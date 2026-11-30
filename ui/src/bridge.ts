import { invoke, isTauri, convertFileSrc } from "@tauri-apps/api/core";
import {
  emptyTaste,
  frequencies,
  type Track,
  type Album,
  type Taste,
  type Source,
  type Playback,
  type Playlist,
  type ListenEvent,
  type ImportedPlaylist,
  type ImportedTrack,
  type ImportMatch,
} from "./types";
import { aggregateGaps, type MatchGaps } from "./gaps";
export const desktop = isTauri();
export const artUrl = (path: string | null) =>
  path ? (desktop ? convertFileSrc(path) : path) : undefined;

// Browser mode accepts real local files. It has no fabricated songs, playback, or listening history.
let tracks: Track[] = [];
let sources: Source[] = [];
const files = new Map<string, Blob>();
let taste: Taste = emptyTaste();
try {
  taste = {
    ...emptyTaste(),
    ...JSON.parse(localStorage.getItem("awake-taste-v1") || "{}"),
  };
} catch {
  /* recover to empty state */
}
function persist() {
  localStorage.setItem("awake-taste-v1", JSON.stringify(taste));
}

// e2e 假曲库（仅浏览器预览 + ?e2e=1）：120 张专辑供专辑墙五模式点验。
// 桌面端不注入，不伪造真实数据；浏览器 mock 的专辑由曲目派生，走同一条 load_library 流。
if (!desktop && new URLSearchParams(window.location.search).has("e2e")) {
  for (let i = 0; i < 120; i++) {
    const title = `${String.fromCharCode(65 + (i % 26))}-辑 ${String(i + 1).padStart(3, "0")}`;
    const artist = `艺人 ${1 + (i % 17)}`;
    const year = 1970 + ((i * 7) % 55);
    const count = 1 + ((i * 5) % 18);
    for (let k = 0; k < count; k++) {
      tracks.push({
        id: `e2e-track-${i}-${k}`,
        title: `曲目 ${k + 1}`,
        artist,
        album_artist: artist,
        album: title,
        genre: "e2e",
        year,
        track_number: k + 1,
        disc_number: 1,
        duration: 180,
        sample_rate: 44100,
        bit_depth: 16,
        channels: 2,
        codec: "wav",
        source_id: "e2e",
        locator: "",
        file_size: 0,
        artwork_path: null,
        play_count: (i * 13 + k) % 40,
        favorite: false,
        is_remote: false,
      });
    }
  }
  sources.push({
    id: "e2e",
    kind: "e2e",
    name: "e2e 假曲库",
    url: "浏览器预览注入",
    track_count: tracks.length,
  });
  // 内置声学测试信号（与桌面首启自动导入的 Awake Lab 对应），
  // 供 ⌘K「测试音沉底」行为的点验——它们必须不出现在默认首屏。
  const TONES = [
    "低频原点", "中频指针", "高频星尘", "白噪底噪", "粉噪潮汐",
    "和弦共鸣", "全频扫掠", "低频拍频", "方波泛音",
  ];
  TONES.forEach((title, i) => {
    tracks.push({
      id: `e2e-tone-${i}`,
      title,
      artist: "Awake Lab",
      album_artist: "Awake Lab",
      album: "声学测试信号",
      genre: "tone",
      year: 2026,
      track_number: i + 1,
      disc_number: 1,
      duration: 30,
      sample_rate: 44100,
      bit_depth: 16,
      channels: 2,
      codec: "wav",
      source_id: "e2e-tones",
      locator: "",
      file_size: 0,
      artwork_path: null,
      play_count: 0,
      favorite: false,
      is_remote: false,
    });
  });
  sources.push({
    id: "e2e-tones",
    kind: "e2e",
    name: "Awake Lab 测试信号",
    url: "浏览器预览注入",
    track_count: TONES.length,
  });
}
const audio = new Audio();
let objectUrl: string | undefined;
let context: AudioContext | undefined;
let filters: BiquadFilterNode[] = [];
let preamp: GainNode | undefined;
let volume: GainNode | undefined;
let current: Track | undefined;
let error: string | null = null;
audio.addEventListener("error", () => {
  error = "浏览器无法解码这个格式，请使用桌面版或导入 WAV / MP3。";
});
function graph() {
  if (context) return;
  context = new AudioContext();
  let node: AudioNode = context.createMediaElementSource(audio);
  preamp = context.createGain();
  node.connect(preamp);
  node = preamp;
  filters = frequencies.map((f) => {
    const filter = context!.createBiquadFilter();
    filter.type = "peaking";
    filter.frequency.value = Math.min(f, context!.sampleRate * 0.49);
    filter.Q.value = 4.31847;
    node.connect(filter);
    node = filter;
    return filter;
  });
  volume = context.createGain();
  volume.gain.value = 0.7;
  node.connect(volume);
  volume.connect(context.destination);
}
function albums(): Album[] {
  const groups = new Map<string, Track[]>();
  for (const t of tracks) {
    const key = `${t.album_artist || t.artist}|${t.album}`;
    groups.set(key, [...(groups.get(key) || []), t]);
  }
  return [...groups.entries()].map(([id, ts]) => ({
    id,
    title: ts[0].album,
    artist: ts[0].artist,
    year: null,
    artwork_path: null,
    tracks: ts,
  }));
}
function ranked(prompt = "", sourceIds: string[] = []) {
  return tracks
    .filter((t) => !sourceIds.length || sourceIds.includes(t.source_id))
    .map((t) => {
      const full = `${t.title} ${t.artist} ${t.album} ${t.genre}`.toLowerCase();
      const matched = prompt
        .toLowerCase()
        .split(/[\s，,、]+/)
        .filter(Boolean)
        .some((s) => full.includes(s));
      const events = taste.events.filter((e) => e.track_id === t.id);
      const skips = events.filter((e) => e.skipped && e.seconds < 30).length;
      const favorite = taste.favorites.includes(t.id);
      const likedArtist = tracks.some(
        (x) => x.artist === t.artist && taste.favorites.includes(x.id),
      );
      const score =
        (matched ? 5 : 0) +
        (favorite ? 3 : 0) +
        (likedArtist ? 1 : 0) -
        skips * 4 -
        events.filter((e) => e.completed).length * 0.35;
      return {
        track: t,
        score,
        reason: matched
          ? "匹配你的描述"
          : favorite
            ? "你收藏过这首歌"
            : likedArtist
              ? "接近你喜欢的艺人"
              : "先从你的曲库认识你",
      };
    })
    .sort((a, b) => b.score - a.score || a.track.id.localeCompare(b.track.id))
    .slice(0, 30);
}

// Native and browser adapters share the same application contract.
export async function call<T = unknown>(
  command: string,
  args: Record<string, any> = {},
): Promise<T> {
  if (desktop) return invoke<T>(command, args);
  let result: unknown;
  switch (command) {
    case "get_services":
      result = { curator: null, music: null };
      break;
    case "load_library":
      result = { tracks, albums: albums(), sources };
      break;
    case "get_taste":
      result = {
        ...taste,
        playlists: taste.playlists.map((p) =>
          p.smart
            ? {
                ...p,
                track_ids: ranked(p.prompt, p.source_ids).map(
                  (r) => r.track.id,
                ),
              }
            : p,
        ),
      };
      break;
    case "frontend_ready":
    case "set_traffic_lights":
      break;
    case "output_device":
      result = {
        name: "浏览器默认输出",
        sample_rate: context?.sampleRate || 0,
        channels: 2,
      };
      break;
    case "scan_library":
      throw new Error("浏览器中请使用“导入音频”；文件夹扫描请在桌面版使用。");
    case "backup_export":
    case "backup_export_file":
    case "backup_inspect":
    case "backup_restore":
      throw new Error("加密备份需要桌面版：请在 Awake 桌面应用中导出或恢复。");
    case "handoff_start":
    case "handoff_status":
    case "handoff_stop":
      throw new Error(
        "接力接收需要桌面版：请让手机与电脑在同一局域网，并用桌面版接收。",
      );
    case "handoff_scan_phones":
    case "handoff_send_to_phone":
      throw new Error(
        "接力到手机需要桌面版：请在 Awake 桌面应用里把当前曲目交给同一 Wi-Fi 的手机。",
      );
    case "playlist_import_fetch":
    case "playlist_import_file":
    case "playlist_import_match":
      throw new Error(
        "歌单导入需要桌面版后端支持，浏览器预览里暂不可用。",
      );
    case "play_track": {
      const t = tracks.find(
        (t) =>
          t.locator === args.req.locator && t.source_id === args.req.source_id,
      );
      if (!t || !files.has(t.id)) throw new Error("请重新导入本地音频文件。");
      graph();
      await context!.resume();
      audio.pause();
      if (objectUrl) URL.revokeObjectURL(objectUrl);
      objectUrl = URL.createObjectURL(files.get(t.id)!);
      audio.src = objectUrl;
      current = t;
      error = null;
      if (args.req.gains)
        await call("set_eq_curve", {
          req: { gains: args.req.gains, preamp: 0 },
        });
      await audio.play();
      result = t.locator;
      break;
    }
    case "stop_playback":
      audio.pause();
      audio.currentTime = 0;
      break;
    case "pause_playback":
      if (args.paused) audio.pause();
      else await audio.play();
      break;
    case "seek_playback":
      audio.currentTime = Math.min(args.seconds, audio.duration || 0);
      break;
    case "set_volume":
      graph();
      volume!.gain.setTargetAtTime(args.volume, context!.currentTime, 0.015);
      break;
    case "playback_status":
      result = {
        state: error
          ? "error"
          : audio.ended
            ? "ended"
            : !current
              ? "idle"
              : audio.paused
                ? "paused"
                : "playing",
        current: current?.locator || null,
        position: audio.currentTime,
        duration: Number.isFinite(audio.duration) ? audio.duration : 0,
        device: "浏览器默认输出",
        output_rate: context?.sampleRate || 0,
        source_rate: 0,
        error,
      } satisfies Playback;
      break;
    case "set_eq_curve": {
      graph();
      const gains = args.req.gains as number[];
      const count = 512;
      const fs = new Float32Array(count);
      for (let i = 0; i < count; i++)
        fs[i] = 20 * Math.pow(1000, i / (count - 1));
      const sum = new Float32Array(count);
      filters.forEach((filter, i) => {
        filter.gain.value = gains[i];
        const mag = new Float32Array(count),
          phase = new Float32Array(count);
        filter.getFrequencyResponse(fs, mag, phase);
        for (let j = 0; j < count; j++)
          if (Number.isFinite(mag[j]) && mag[j] > 0)
            sum[j] += 20 * Math.log10(mag[j]);
      });
      const headroom = gains.every((g) => g === 0)
        ? 0
        : -(Math.max(0, ...sum) + 1);
      preamp!.gain.setTargetAtTime(
        Math.pow(10, headroom / 20),
        context!.currentTime,
        0.015,
      );
      result = { gains, preamp: headroom };
      break;
    }
    case "recommend":
      result = ranked(args.prompt, args.sourceIds);
      break;
    case "record_listen":
      taste.events.push({ ...(args.event as ListenEvent), at: Date.now() });
      taste.events = taste.events.slice(-5000);
      persist();
      break;
    case "toggle_favorite": {
      const id = args.trackId;
      const exists = taste.favorites.includes(id);
      taste.favorites = exists
        ? taste.favorites.filter((x) => x !== id)
        : [...taste.favorites, id];
      persist();
      result = !exists;
      break;
    }
    case "save_playlist": {
      const p = { ...(args.playlist as Playlist) };
      p.id ||= crypto.randomUUID();
      taste.playlists = taste.playlists.filter((x) => x.id !== p.id);
      taste.playlists.push(p);
      persist();
      result = p;
      break;
    }
    case "delete_playlist":
      taste.playlists = taste.playlists.filter((p) => p.id !== args.id);
      persist();
      break;
    case "save_sound_profile":
      taste.sound_profiles[args.device] = [...args.gains];
      persist();
      break;
    case "save_creation_brief": {
      const brief = {
        id: crypto.randomUUID(),
        prompt: args.prompt,
        created_at: Date.now(),
      };
      taste.briefs.push(brief);
      persist();
      result = brief;
      break;
    }
    // 台站目录：浏览器预览用一份标注清楚的假数据，让布局能看、能滚动。
    // 这里**不假装能联网判定**——真实判定只在桌面版由 Rust 做。
    case "list_radio_stations":
      result = {
        server: "https://de1.api.radio-browser.info（浏览器预览，示例数据）",
        fetched: 3,
        shown: 3,
        hidden: 1,
        note: "浏览器预览：这些是示例台站，不是真实目录",
        stations: [
          {
            uuid: "demo-1",
            name: "Radio Swiss Jazz",
            url: "https://example.invalid/jazz.mp3",
            homepage: "",
            favicon: "",
            tags: ["jazz"],
            country: "Switzerland",
            codec: "MP3",
            bitrate: 128,
            votes: 4210,
            clicks: 98000,
            support: "yes",
            verdict: "未探测（声明 MP3，解码器支持）",
            can_play: true,
            needs_ffmpeg: false,
            probed_at_ms: 0,
          },
          {
            uuid: "demo-2",
            name: "France Musique Classique",
            url: "https://example.invalid/classique.aac",
            homepage: "",
            favicon: "",
            tags: ["classical"],
            country: "France",
            codec: "AAC",
            bitrate: 192,
            votes: 3100,
            clicks: 61000,
            support: "yes",
            verdict: "可播（探测为 aac）",
            can_play: true,
            needs_ffmpeg: false,
            probed_at_ms: Date.now() - 3600_000,
          },
          {
            uuid: "demo-3",
            name: "Opus Test Stream",
            url: "https://example.invalid/test.opus",
            homepage: "",
            favicon: "",
            tags: ["talk"],
            country: "Germany",
            codec: "OPUS",
            bitrate: 96,
            votes: 55,
            clicks: 900,
            support: "no",
            verdict: "opus 需要打开「用 ffmpeg 兜底」才能播放",
            can_play: false,
            needs_ffmpeg: true,
            probed_at_ms: 0,
          },
        ],
      };
      break;
    case "probe_radio_station":
      throw new Error("探测要真的连流，浏览器预览里不做；请在桌面版试。");
    default:
      throw new Error(`浏览器模式暂不支持 ${command}`);
  }
  return result as T;
}

// 歌单导入：命令契约由 Rust 端实现，字段为 snake_case。
// Tauri v2 会把 JS 的 camelCase 参数映射到 Rust 的 snake_case；
// 这里同时带上 snake_case 键，兼容未开启默认映射的后端命令。
export async function playlistImportFetch(
  source: string,
  input: string,
): Promise<ImportedPlaylist> {
  return call<ImportedPlaylist>("playlist_import_fetch", { source, input });
}

export async function playlistImportFile(
  fileName: string,
  content: string,
): Promise<ImportedPlaylist> {
  return call<ImportedPlaylist>("playlist_import_file", {
    fileName,
    file_name: fileName,
    content,
  });
}

export async function playlistImportMatch(
  tracks: ImportedTrack[],
): Promise<ImportMatch[]> {
  return call<ImportMatch[]>("playlist_import_match", { tracks });
}

export async function importAudio(input: FileList) {
  const id = "browser-local";
  for (const file of Array.from(input)) {
    const trackId = `${file.name}-${file.size}-${file.lastModified}`;
    if (files.has(trackId)) continue;
    const url = URL.createObjectURL(file);
    const probe = new Audio();
    probe.preload = "metadata";
    probe.src = url;
    const seconds = await new Promise<number>((resolve) => {
      const timeout = window.setTimeout(() => resolve(0), 4000);
      const done = (value: number) => {
        clearTimeout(timeout);
        resolve(value);
      };
      probe.onloadedmetadata = () =>
        done(Number.isFinite(probe.duration) ? probe.duration : 0);
      probe.onerror = () => done(0);
    });
    probe.removeAttribute("src");
    probe.load();
    URL.revokeObjectURL(url);
    files.set(trackId, file);
    const title = file.name.replace(/\.[^.]+$/, "");
    tracks.push({
      id: trackId,
      title,
      artist: "本地导入",
      album_artist: "本地导入",
      album: "我的音乐",
      genre: "",
      year: null,
      track_number: null,
      disc_number: null,
      duration: seconds,
      sample_rate: 0,
      bit_depth: 0,
      channels: 2,
      codec: file.name.split(".").pop() || "",
      source_id: id,
      locator: trackId,
      file_size: file.size,
      artwork_path: null,
      play_count: 0,
      favorite: false,
      is_remote: false,
    });
  }
  sources = [
    {
      id,
      kind: "local",
      name: "本地导入",
      url: "本次浏览器会话",
      track_count: tracks.length,
    },
  ];
}

// 加密备份 / 接力接收：命令契约由 Rust 端实现（docs/backup-format.md、
// docs/handoff-protocol.md），参数 camelCase 传入，返回字段 snake_case。
export interface BackupPreview {
  schema: string;
  version: number;
  exported_at_ms: number;
  device: string;
  tracks: number;
  playlists: number;
  favorites: number;
  bytes: number;
}

export interface BackupRestoreResult {
  schema: string;
  tracks: number;
  playlists: number;
  favorites: number;
  safety_copy?: string | null;
}

export interface HandoffSession {
  code: string;
  port: number;
  name: string;
  url_hint: string;
}

export interface HandoffStatus {
  active: boolean;
  code: string;
  port: number;
  name: string;
  last_message: string;
}

export interface HandoffReceived {
  title: string;
  position: number;
  matched: boolean;
}

/** 局域网里等待接力的手机（协议 v2，电脑 → 手机）。 */
export interface PhoneDevice {
  name: string;
  host: string;
  port: number;
  address: string;
}

/** 发到手机后的结果，text 是可直接展示的中文。 */
export interface PhoneHandoffResult {
  ok: boolean;
  matched: boolean;
  title: string;
  text: string;
}

export async function backupExport(password: string): Promise<string> {
  return call<string>("backup_export", { password });
}

/** 桌面端优先：由 Rust 直接写入 Downloads，避免 WKWebView 静默取消 Blob 下载。 */
export async function backupExportFile(password: string): Promise<string> {
  return call<string>("backup_export_file", { password });
}

export async function backupInspect(
  file: string,
  password: string,
): Promise<BackupPreview> {
  return call<BackupPreview>("backup_inspect", { file, password });
}

export async function backupRestore(
  file: string,
  password: string,
): Promise<BackupRestoreResult> {
  return call<BackupRestoreResult>("backup_restore", { file, password });
}

export async function handoffStart(): Promise<HandoffSession> {
  return call<HandoffSession>("handoff_start");
}

export async function handoffStatus(): Promise<HandoffStatus> {
  return call<HandoffStatus>("handoff_status");
}

export async function handoffStop(): Promise<void> {
  await call("handoff_stop");
}

/** 浏览局域网内正在等待接力的手机；浏览器预览里没有这个能力。 */
export async function handoffScanPhones(): Promise<PhoneDevice[]> {
  return call<PhoneDevice[]>("handoff_scan_phones");
}

/** 把当前曲目与进度发到指定手机；配对码由用户输入，不落盘。 */
export async function handoffSendToPhone(
  device: { name: string; host: string; port: number },
  code: string,
): Promise<PhoneHandoffResult> {
  return call<PhoneHandoffResult>("handoff_send_to_phone", {
    host: device.host,
    port: device.port,
    name: device.name,
    code,
  });
}

// 只在桌面版注册监听；浏览器预览直接返回 null，不触碰 Tauri 事件系统。
export async function listenHandoffReceived(
  handler: (payload: HandoffReceived) => void,
): Promise<(() => void) | null> {
  if (!desktop) return null;
  const { listen } = await import("@tauri-apps/api/event");
  return listen<HandoffReceived>("handoff://received", (event) =>
    handler(event.payload),
  );
}

/** 实时频谱帧：32 段 dB（-90..6，对数分布 20 Hz–20 kHz），50ms 一帧，来自播放管线的采样环。 */
export async function listenSpectrum(
  handler: (bands: number[]) => void,
): Promise<(() => void) | null> {
  if (!desktop) return null;
  const { listen } = await import("@tauri-apps/api/event");
  return listen<number[]>("awake://spectrum-frame", (event) =>
    handler(event.payload),
  );
}

// ---------------------------------------------------------------- G1：洞察与新预设

export type { MatchGap, MatchGaps } from "./gaps";

/**
 * 歌单匹配后的缺口聚合：谁缺、缺几首。
 * 桌面版走后端（同一份规则，Rust 有测试）；浏览器预览走 `aggregateGaps`，
 * 两边口径由 `gaps.test.ts` 和 Rust 的 `gap_tests` 各守一侧。
 */
export async function playlistImportGaps(
  matches: ImportMatch[],
): Promise<MatchGaps> {
  if (desktop) return call<MatchGaps>("playlist_import_gaps", { matches });
  return aggregateGaps(matches);
}

export interface AiPreset {
  id: string;
  label: string;
  kind: string;
  endpoint: string;
  model: string;
  note: string;
  docs: string;
}

/** 预置平台清单：只有地址、模型名和说明，没有任何密钥或额度。 */
export async function aiPresets(): Promise<AiPreset[]> {
  if (!desktop) return [];
  return call<AiPreset[]>("ai_presets");
}

export interface CoverageBucket {
  label: string;
  total: number;
  heard: number;
}
export interface Coverage {
  total: number;
  heard: number;
  unheard: number;
  percent: number;
  by_artist: CoverageBucket[];
  by_decade: CoverageBucket[];
  by_genre: CoverageBucket[];
}
export interface Achievement {
  id: string;
  title: string;
  detail: string;
  progress: number;
  target: number;
  unlocked: boolean;
  punchline: string;
}

/** 曲库覆盖度：本地算，不联网。 */
export async function libraryCoverage(): Promise<Coverage> {
  if (!desktop) throw new Error("曲库洞察需要桌面版：请在 Awake 桌面应用中查看。");
  return call<Coverage>("library_coverage");
}

/** 听歌成就：全部来自本地收听事件。 */
export async function listeningAchievements(): Promise<Achievement[]> {
  if (!desktop) throw new Error("听歌成就需要桌面版：请在 Awake 桌面应用中查看。");
  return call<Achievement[]>("listening_achievements");
}
