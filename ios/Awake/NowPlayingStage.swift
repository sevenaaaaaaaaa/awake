import SwiftUI
import UIKit

/// 正在播放页的主视觉组件。
///
/// 这一页以前是「把设置页的东西从上往下摊开」：封面 112pt、歌词在页面最底部、
/// 每一项都是同样字号的 caption。这里把结构固定成一条纵深：
/// 环境色 → 封面 → 曲名 → 跟随歌词 → 进度 → 传输 → 折叠的仪器区。
///
/// 动效只有两种，和 design-system 的约定一致：
/// 1. 环境层 9 秒的呼吸（透明度与 2% 缩放），暂停即停；
/// 2. 歌词换行 0.28 秒的位移。
/// 没有旋转、没有弹跳、没有超过 300ms 的过渡；减弱动效时全部静止。

// MARK: - 封面取色

/// 从封面图取一个环境色。只取一次（按文件名缓存），失败时退回中性色。
///
/// 不做「每帧取色」：这一层是背景氛围，不是音频可视化，不该跟着播放跳。
enum ArtworkPalette {
  private static let cache = NSCache<NSString, UIColor>()

  @MainActor static func color(for artwork: String?, store: MobileStore) -> Color {
    let neutral = Color(uiColor: UIColor(red: 0.42, green: 0.47, blue: 0.56, alpha: 1))
    guard let artwork, let url = store.artworkURL(artwork) else { return neutral }
    if let cached = cache.object(forKey: artwork as NSString) { return Color(uiColor: cached) }
    guard let image = UIImage(contentsOfFile: url.path), let cg = image.cgImage else {
      return neutral
    }
    let color = average(of: cg) ?? UIColor(red: 0.42, green: 0.47, blue: 0.56, alpha: 1)
    cache.setObject(color, forKey: artwork as NSString)
    return Color(uiColor: color)
  }

  /// 缩到 1×1 求平均。比 CIFilter 便宜，也比按主色做直方图稳定。
  private static func average(of image: CGImage) -> UIColor? {
    var pixel = [UInt8](repeating: 0, count: 4)
    guard
      let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    let r = CGFloat(pixel[0]) / 255, g = CGFloat(pixel[1]) / 255, b = CGFloat(pixel[2]) / 255
    // 压亮度范围：太黑的环境层看不出呼吸，太亮会盖住文字。
    // 0.9.56 把带宽再收一档（0.20–0.28）：不同封面之间「深浅不一」的反馈，
    // 就是这一层跟封面走了太远——现在只保留「有一点来自封面」的暗示。
    let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    let lift = max(0.20, min(0.28, luminance))
    let scale = lift / max(0.08, luminance)
    return UIColor(
      red: min(1, r * scale), green: min(1, g * scale), blue: min(1, b * scale), alpha: 1)
  }
}

// MARK: - 环境层

/// 播放页背景：皮肤底色 + 两团来自封面的柔光。
///
/// 呼吸只在播放时进行，用 `repeatForever` 交给 Core Animation，不逐帧重算布局。
struct PlaybackAmbience: View {
  @EnvironmentObject var store: MobileStore
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
  @Environment(\.awakeReducedMotion) private var forcedReduceMotion

  var artwork: String?
  var playing: Bool
  @State private var breathing = false

  private var reduceMotion: Bool { systemReduceMotion || forcedReduceMotion }

  var body: some View {
    let tint = ArtworkPalette.color(for: artwork, store: store)
    ZStack {
      Color(hex: store.state.skin.colors.bg)
      // 强度压到主界面同一套色阶能接受的量：以前的 0.62 让播放页像另一套配色，
      // 0.9.56 再收一档（0.20/0.08）：换歌时背景不再「忽明忽暗」。
      RadialGradient(
        colors: [tint.opacity(0.20), tint.opacity(0.07), .clear],
        center: UnitPoint(x: 0.22, y: 0.12), startRadius: 0, endRadius: 460
      )
      .scaleEffect(breathing ? 1.12 : 1.0)
      .opacity(breathing ? 1.0 : 0.82)
      RadialGradient(
        colors: [tint.opacity(0.10), .clear],
        center: UnitPoint(x: 0.86, y: 0.62), startRadius: 0, endRadius: 380
      )
      .scaleEffect(breathing ? 1.0 : 1.08)
      .opacity(breathing ? 0.88 : 0.64)
      // 底部压一层底色，保证歌词与时间在任何封面上都读得清。
      LinearGradient(
        colors: [.clear, Color(hex: store.state.skin.colors.bg).opacity(0.55)],
        startPoint: .center, endPoint: .bottom)
    }
    .ignoresSafeArea()
    .allowsHitTesting(false)
    .animation(
      reduceMotion ? nil : .easeInOut(duration: 9).repeatForever(autoreverses: true),
      value: breathing
    )
    .onAppear { breathing = playing && !reduceMotion }
    .onChange(of: playing) { _, value in breathing = value && !reduceMotion }
    .onChange(of: reduceMotion) { _, value in breathing = playing && !value }
  }
}

// MARK: - 封面

/// 首屏封面：圆角 + 一层很浅的投影，播放时随环境层一起「呼吸」。
struct HeroArtwork: View {
  @EnvironmentObject var store: MobileStore
  @EnvironmentObject var player: MobilePlayer
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
  @Environment(\.awakeReducedMotion) private var forcedReduceMotion

  var song: Song
  var size: CGFloat
  var playing: Bool

  @State private var expanded = false
  private var reduceMotion: Bool { systemReduceMotion || forcedReduceMotion }

  var body: some View {
    PlayerPlate(title: song.title, artwork: song.artwork, size: size)
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 16, style: .continuous)
          .stroke(Color.white.opacity(0.08), lineWidth: 0.5))
      .shadow(color: .black.opacity(0.42), radius: 24, x: 0, y: 16)
      .scaleEffect(expanded ? 1.012 : 1.0)
      .animation(
        reduceMotion ? nil : .easeInOut(duration: 12).repeatForever(autoreverses: true),
        value: expanded
      )
      .onAppear { expanded = playing && !reduceMotion }
      .onChange(of: playing) { _, value in expanded = value && !reduceMotion }
      .accessibilityHidden(true)
  }
}

// MARK: - 跟随歌词

/// 歌词舞台：全屏独立态，同时支持 LRC 精确同步与纯文本进度自动滚动，并集成一键 AI 生成时间轴。
struct LyricsStage: View {
  @EnvironmentObject var store: MobileStore
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
  @Environment(\.awakeReducedMotion) private var forcedReduceMotion

  var song: Song
  var position: Double
  var duration: Double
  var onSeek: (Double) -> Void
  var onEdit: () -> Void

  @State private var syncingAI = false
  @State private var aiNote = ""

  private var reduceMotion: Bool { systemReduceMotion || forcedReduceMotion }
  private var rawLyrics: String { song.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
  private var lines: [LyricLine] { MediaLyrics.parseCached(rawLyrics) }
  private var plainLines: [String] { lines.isEmpty ? MediaLyrics.plainLines(rawLyrics) : [] }
  private var current: Int { MediaLyrics.currentIndex(lines, at: position) ?? 0 }

  private var aiReady: Bool {
    !store.state.curatorModel.isEmpty && store.state.curatorURL == store.state.curatorCredentialEndpoint
  }

  /// 纯文本歌词按歌曲总时长估算当前行（前 5% 前奏、中间 90% 均匀推进、末 5% 尾奏），
  /// 即使尚未生成 LRC 时间轴，歌词也能随歌曲播放平滑滚动与高亮。
  private var estimatedPlainIndex: Int {
    guard !plainLines.isEmpty else { return 0 }
    let total = max(1, duration > 0 ? duration : song.duration)
    let start = total * 0.05
    let span = max(1, total * 0.90)
    let ratio = max(0, min(0.9999, (position - start) / span))
    return min(plainLines.count - 1, max(0, Int(ratio * Double(plainLines.count))))
  }

  private func estimatedPlainTime(for index: Int) -> Double {
    guard !plainLines.isEmpty else { return 0 }
    let total = max(1, duration > 0 ? duration : song.duration)
    return total * 0.05 + (Double(index) / Double(plainLines.count)) * total * 0.90
  }

  var body: some View {
    Group {
      if !lines.isEmpty {
        syncedStage
      } else if !plainLines.isEmpty {
        plainStage
      } else {
        emptyState
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var syncedStage: some View {
    ScrollViewReader { proxy in
      ScrollView(showsIndicators: false) {
        LazyVStack(alignment: .leading, spacing: 18) {
          Color.clear.frame(height: 60)
          ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            let isCurrent = index == current
            Button {
              onSeek(line.time)
            } label: {
              Text(line.text)
                .font(isCurrent ? .title3.weight(.semibold) : .body)
                .foregroundStyle(
                  isCurrent
                    ? Color(hex: store.state.skin.colors.text)
                    : Color(hex: store.state.skin.colors.muted).opacity(0.62))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .id(index)
            .accessibilityLabel("跳到 \(clock(line.time))：\(line.text)")
          }
          Color.clear.frame(height: 120)
        }
        .padding(.horizontal, 4)
      }
      .mask(
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: 0.1),
            .init(color: .black, location: 0.88),
            .init(color: .clear, location: 1),
          ], startPoint: .top, endPoint: .bottom)
      )
      .onAppear { proxy.scrollTo(current, anchor: .center) }
      .onChange(of: current) { _, next in
        if reduceMotion {
          proxy.scrollTo(next, anchor: .center)
        } else {
          withAnimation(.easeOut(duration: 0.28)) {
            proxy.scrollTo(next, anchor: .center)
          }
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("歌词")
      .accessibilityValue(lines.indices.contains(current) ? lines[current].text : "")
    }
  }

  private var plainStage: some View {
    VStack(spacing: 8) {
      HStack(spacing: 8) {
        Text("进度估算同步")
          .font(.caption2)
          .foregroundStyle(Color(hex: store.state.skin.colors.muted))
        Spacer(minLength: 0)
        Button {
          Task { await runAISync() }
        } label: {
          HStack(spacing: 5) {
            if syncingAI {
              ProgressView().controlSize(.mini)
            } else {
              Image(systemName: "sparkles").font(.caption2)
            }
            Text(syncingAI ? "AI 对齐中…" : "AI 生成精确时间轴")
              .font(.caption.weight(.medium))
          }
          .foregroundStyle(Color(hex: store.state.skin.colors.text))
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(Capsule().fill(Color(hex: store.state.skin.colors.surface).opacity(0.85)))
          .overlay(Capsule().stroke(Color(hex: store.state.skin.colors.border), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(syncingAI)
      }
      .padding(.top, 6)

      if !aiNote.isEmpty {
        Text(aiNote)
          .font(.caption2)
          .foregroundStyle(Color(hex: store.state.skin.colors.muted))
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      ScrollViewReader { proxy in
        ScrollView(showsIndicators: false) {
          LazyVStack(alignment: .leading, spacing: 18) {
            Color.clear.frame(height: 36)
            ForEach(Array(plainLines.enumerated()), id: \.offset) { index, line in
              let isCurrent = index == estimatedPlainIndex
              Button {
                onSeek(estimatedPlainTime(for: index))
              } label: {
                Text(line)
                  .font(isCurrent ? .title3.weight(.semibold) : .body)
                  .foregroundStyle(
                    isCurrent
                      ? Color(hex: store.state.skin.colors.text)
                      : Color(hex: store.state.skin.colors.muted).opacity(0.62))
                  .multilineTextAlignment(.leading)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.vertical, 2)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
              .id(index)
            }
            Color.clear.frame(height: 120)
          }
          .padding(.horizontal, 4)
        }
        .mask(
          LinearGradient(
            stops: [
              .init(color: .clear, location: 0),
              .init(color: .black, location: 0.08),
              .init(color: .black, location: 0.88),
              .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
        )
        .onAppear { proxy.scrollTo(estimatedPlainIndex, anchor: .center) }
        .onChange(of: estimatedPlainIndex) { _, next in
          if reduceMotion {
            proxy.scrollTo(next, anchor: .center)
          } else {
            withAnimation(.easeOut(duration: 0.28)) {
              proxy.scrollTo(next, anchor: .center)
            }
          }
        }
      }
    }
    .accessibilityLabel("歌词")
  }

  @MainActor
  private func runAISync() async {
    guard aiReady else {
      aiNote = "请先在「设置 → AI 模型」中配置模型与密钥，即可一键生成 LRC 时间轴。"
      return
    }
    syncingAI = true
    aiNote = ""
    defer { syncingAI = false }
    do {
      _ = try await store.aiSyncLyrics(for: song.id, duration: duration)
      aiNote = ""
    } catch {
      aiNote = "AI 对齐失败：" + error.localizedDescription
    }
  }

  private var emptyState: some View {
    VStack(spacing: 12) {
      Image(systemName: "quote.bubble")
        .font(.title2)
        .foregroundStyle(Color(hex: store.state.skin.colors.muted).opacity(0.6))
      Text("还没有歌词")
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Color(hex: store.state.skin.colors.text))
      Text("导入 LRC 或粘贴歌词后，这里会跟着播放逐行滚动。")
        .font(.footnote)
        .foregroundStyle(Color(hex: store.state.skin.colors.muted))
        .multilineTextAlignment(.center)
      Button("添加歌词") { onEdit() }
        .font(.footnote.weight(.medium))
        .buttonStyle(.borderless)
        .accessibilityIdentifier("addLyricsFromStage")
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(.horizontal, 24)
    .accessibilityIdentifier("lyricsEmptyState")
  }
}

/// 封面主屏里的单行歌词预览：同步 LRC 或纯文本估算行都实时更新，轻点切入全屏歌词态。
struct LyricPreviewLine: View {
  @EnvironmentObject var store: MobileStore
  var song: Song
  var position: Double
  var duration: Double
  var onTap: () -> Void

  private var previewText: String? {
    let raw = song.lyrics?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !raw.isEmpty else { return nil }
    let synced = MediaLyrics.parseCached(raw)
    if let idx = MediaLyrics.currentIndex(synced, at: position), synced.indices.contains(idx) {
      return synced[idx].text
    }
    if let first = synced.first { return first.text }
    let plain = MediaLyrics.plainLines(raw)
    guard !plain.isEmpty else { return nil }
    let total = max(1, duration > 0 ? duration : song.duration)
    let ratio = max(0, min(0.9999, (position - total * 0.05) / max(1, total * 0.90)))
    let idx = min(plain.count - 1, max(0, Int(ratio * Double(plain.count))))
    return plain[idx]
  }

  var body: some View {
    if let text = previewText {
      Button(action: onTap) {
        Text(text)
          .font(.footnote)
          .foregroundStyle(Color(hex: store.state.skin.colors.muted))
          .lineLimit(1)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 4)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("查看歌词：\(text)")
    }
  }
}

// MARK: - 进度

struct PlayerProgressBar: View {
  @EnvironmentObject var store: MobileStore
  var position: Double
  var duration: Double
  var onSeek: (Double) -> Void

  private var progress: Double {
    guard duration > 0 else { return 0 }
    return min(1, max(0, position / duration))
  }

  var body: some View {
    VStack(spacing: 6) {
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Capsule()
            .fill(Color(hex: store.state.skin.colors.border))
            .frame(height: 3)
          Capsule()
            .fill(Color(hex: store.state.skin.colors.text))
            .frame(width: max(2, geo.size.width * progress), height: 3)
          Circle()
            .fill(Color(hex: store.state.skin.colors.text))
            .frame(width: progress > 0 ? 9 : 0, height: progress > 0 ? 9 : 0)
            .offset(x: max(0, geo.size.width * progress - 4.5))
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { value in
            guard duration > 0, geo.size.width > 0 else { return }
            let ratio = max(0, min(1, value.location.x / geo.size.width))
            onSeek(Double(ratio) * duration)
          })
      }
      .frame(height: 24)
      HStack {
        Text(clock(position))
        Spacer(minLength: 8)
        Text(clock(duration))
      }
      .font(.caption.monospacedDigit())
      .foregroundStyle(Color(hex: store.state.skin.colors.muted))
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("播放进度")
    .accessibilityValue("\(clock(position))，共 \(clock(duration))")
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: onSeek(min(duration, position + 10))
      case .decrement: onSeek(max(0, position - 10))
      @unknown default: break
      }
    }
  }
}

// MARK: - 传输

struct PlayerTransportDeck: View {
  @EnvironmentObject var store: MobileStore
  var playing: Bool
  var onPrevious: () -> Void
  var onToggle: () -> Void
  var onNext: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      Button(action: onPrevious) {
        Image(systemName: "backward.end.fill")
          .font(.title3.weight(.medium))
          .foregroundStyle(Color(hex: store.state.skin.colors.muted))
          .frame(width: 64, height: 64)
          .contentShape(Rectangle())
      }
      .accessibilityLabel("上一首")
      Spacer(minLength: 0)
      Button(action: onToggle) {
        ZStack {
          Circle()
            .fill(Color(hex: store.state.skin.colors.text))
            .frame(width: 68, height: 68)
            .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
          Image(systemName: playing ? "pause.fill" : "play.fill")
            .font(.title.weight(.semibold))
            .foregroundStyle(Color(hex: store.state.skin.colors.bg))
            .offset(x: playing ? 0 : 2)
        }
      }
      .accessibilityLabel(playing ? "暂停" : "播放")
      Spacer(minLength: 0)
      Button(action: onNext) {
        Image(systemName: "forward.end.fill")
          .font(.title3.weight(.medium))
          .foregroundStyle(Color(hex: store.state.skin.colors.muted))
          .frame(width: 64, height: 64)
          .contentShape(Rectangle())
      }
      .accessibilityLabel("下一首")
    }
  }
}

// MARK: - 实时音频频谱

/// 播放可视化条：主引擎走 AVAudioEngine，直接由 mainMixerNode tap + vDSP FFT 的
/// 真实 28 段频谱能量驱动；仅在 AVPlayer 回退播放冷门容器时降级为柔和动效条。
struct PlaybackBars: View {
  @EnvironmentObject var store: MobileStore
  @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
  @Environment(\.awakeReducedMotion) private var forcedReduceMotion

  var playing: Bool
  var spectrum: [Float] = []
  var isLive: Bool = false
  var barCount = 28

  private var reduceMotion: Bool { systemReduceMotion || forcedReduceMotion }
  private var accent: Color { Color(hex: store.state.skin.colors.accent) }

  var body: some View {
    Group {
      if isLive {
        liveBars
      } else {
        fallbackBars
      }
    }
    .frame(height: 36)
    .accessibilityHidden(true)
  }

  private var liveBars: some View {
    HStack(alignment: .bottom, spacing: 4) {
      ForEach(0..<barCount, id: \.self) { index in
        let level: CGFloat = (playing && !reduceMotion && index < spectrum.count)
          ? CGFloat(max(0, min(1, spectrum[index])))
          : (reduceMotion && playing ? 0.35 : 0)
        Capsule()
          .fill(accent.opacity(0.45 + 0.5 * Double(level)))
          .frame(width: 3, height: 4 + level * 30)
      }
    }
    .frame(height: 36, alignment: .bottom)
    .frame(maxWidth: .infinity)
    .animation(reduceMotion ? nil : .linear(duration: 0.05), value: spectrum)
  }

  private var fallbackBars: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !playing || reduceMotion)) {
      context in
      let t = context.date.timeIntervalSinceReferenceDate
      HStack(alignment: .bottom, spacing: 4) {
        ForEach(0..<barCount, id: \.self) { index in
          Capsule()
            .fill(accent.opacity(0.45))
            .frame(width: 3, height: fallbackHeight(index, at: t))
        }
      }
      .frame(height: 36, alignment: .bottom)
      .frame(maxWidth: .infinity)
    }
  }

  private func fallbackHeight(_ index: Int, at t: TimeInterval) -> CGFloat {
    guard playing else { return 4 }
    if reduceMotion { return 12 }
    let x = Double(index)
    let wave = 0.5 + 0.5 * sin(t * 2.8 + x * 0.45)
    return 4 + CGFloat(wave) * 14
  }
}
