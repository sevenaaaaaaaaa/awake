import AVFoundation
import Accelerate
import Combine
import MediaPlayer
import os

private let audioLog = Logger(subsystem: "com.seven.awake.ios", category: "audio")

struct RouteInfo: Equatable {
  var uid = "unknown"
  var name = "系统输出"
  var transport = "unknown"
  var rate: Double = 0
}
@MainActor final class MobilePlayer: ObservableObject {
  @Published private(set) var song: Song?
  @Published private(set) var playing = false
  @Published private(set) var position: Double = 0
  @Published private(set) var duration: Double = 0
  @Published private(set) var route = RouteInfo()
  @Published private(set) var preamp: Float = 0
  @Published private(set) var spectrum: [Float] = Array(repeating: 0, count: 28)
  @Published private(set) var hasLiveSpectrum = false
  @Published var error = ""
  @Published var volume: Float = 0.7 { didSet { engine.mainMixerNode.outputVolume = volume } }
  @Published private(set) var enhancement = EnhancementState()
  @Published private(set) var activation: EffectActivation?
  @Published private(set) var effectRevision = 0
  @Published private(set) var effectSurface: UUID?
  private var effectSurfaces: [UUID: Int] = [:]
  private var announcedEffect: UUID?
  @Published var bypassed = false {
    didSet {
      guard oldValue != bypassed else { return }
      if applyEQ(), !bypassed { presentEffect(force: true) }
      if bypassed { activation = nil }
    }
  }
  var unreportedSeconds: Double { listened }
  var onListen: ((Song, Double) -> Void)?
  /// 每 15 秒与暂停时报告当前曲目/位置/总时长，供听书进度使用。
  var onProgress: ((Song, Double, Double) -> Void)?
  var artworkResolver: ((Song) -> URL?)?
  private var systemArtworkKey = ""
  private var systemArtwork: MPMediaItemArtwork?
  private let engine = AVAudioEngine(), node = AVAudioPlayerNode(),
    eq = AVAudioUnitEQ(numberOfBands: 31), correction = AVAudioUnitEQ(numberOfBands: 16)
  private var queue: [(Song, URL)] = [], index = 0, generation = 0
  private var files: [AVAudioFile] = [], rate: Double = 48000, anchor: Double = 0,
    timelineOrigin: Double = 0, queuedNext = false
  /// AVAudioFile 打不开的容器（部分 FLAC 变体、APE、DSD…）用 AVPlayer 兜底播放。
  private var fallback: AVPlayer?
  private var fallbackTimeObserver: Any?
  private var fallbackEnd: NSObjectProtocol?
  private var listened: Double = 0, lastPosition: Double = 0, lastProgressReport: Double = -100,
    timer: Timer?
  private var observers: [NSObjectProtocol] = []
  private var gains = Array(repeating: Float(0), count: 31), apo = ""
  private var snapshot = EQSnapshot()
  private var lastPresented: EQSnapshot?
  private let analyzer = SpectrumAnalyzer(bands: 28)
  private var tapInstalled = false
  init() {
    engine.attach(node)
    engine.attach(eq)
    engine.attach(correction)
    engine.mainMixerNode.outputVolume = volume
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main)
      { [weak self] n in
        Task { @MainActor in self?.routeChanged(n) }
      })
    observers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
      ) { [weak self] n in
        Task { @MainActor in self?.interrupted(n) }
      })
    observers.append(
      center.addObserver(
        forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
      ) { [weak self] _ in
        Task { @MainActor in
          self?.pause()
          self?.error = "系统音频服务已重置，请重新播放"
        }
      })
    refreshRoute()
    remoteCommands()
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
  }
  deinit {
    timer?.invalidate()
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
  }
  /// 启动阶段只「配置」，不「激活」，也不再因为配置失败就弹窗。
  ///
  /// 0.9.1 出现过一个一开 App 就弹 `OSStatus error -50` 的警报：`AVAudioSession`
  /// 在 `AwakeApp.init()`（UIApplication 还没启动完）里就被 `setCategory`，
  /// 失败后把系统英文原样塞进 `error`，于是界面弹出一句用户看不懂的话。
  /// 会话没配好不等于播放失败：真正的失败等到 `play()` 再说，而且要说人话。
  func prepareSession() { configureSession(activate: false) }

  @discardableResult
  private func configureSession(activate: Bool = true) -> Bool {
    do {
      let s = AVAudioSession.sharedInstance()
      try s.setCategory(.playback, mode: .default, options: [.allowAirPlay])
      if activate { try s.setActive(true) }
      return true
    } catch {
      audioLog.error(
        "audio session \(activate ? "activate" : "configure", privacy: .public) failed: \(String(describing: error), privacy: .public)"
      )
      if activate { self.error = AudioFailure.describe(error, action: "播放") }
      return false
    }
  }
  func refreshRoute() {
    let s = AVAudioSession.sharedInstance()
    let p = s.currentRoute.outputs.first
    let t = p?.portType
    let transport =
      t == .bluetoothA2DP || t == .bluetoothLE || t == .bluetoothHFP
      ? "bluetooth"
      : t == .usbAudio ? "usb" : t == .headphones ? "analog" : t == .airPlay ? "airplay" : "builtin"
    route = RouteInfo(
      uid: p?.uid ?? "unknown", name: p?.portName ?? "系统输出", transport: transport,
      rate: s.sampleRate)
  }
  @discardableResult
  func useChain(_ chain: ListeningChain?, announce: Bool = true) -> Bool {
    setEQ(
      chain?.gains ?? Array(repeating: 0, count: 31), apo: chain?.apo ?? "",
      origin: chain?.eqOrigin ?? ((chain?.apo.isEmpty ?? true) ? .manual : .imported),
      profile: chain?.headphone ?? route.name, source: chain?.measurementSource ?? "",
      announce: announce)
  }
  @discardableResult
  func setEQ(
    _ values: [Float], apo: String, origin: EQOrigin = .manual,
    profile: String? = nil, source: String = "", announce: Bool = true
  ) -> Bool {
    do {
      // Configure validates the whole request before touching the live Audio Units.
      let nextPreamp = try EQMath.configure(
        eq, correction: correction, gains: values,
        apo: apo, bypassed: bypassed, rate: rate)
      gains = values
      self.apo = apo
      let verifiedOrigin: EQOrigin =
        origin == .ai && source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        ? .manual : origin
      snapshot = EQSnapshot(
        gains: values, apo: apo, origin: verifiedOrigin,
        profile: profile ?? route.name, source: source)
      preamp = nextPreamp
      refreshEnhancement()
      if announce { presentEffect() }
      return true
    } catch {
      self.error = AudioFailure.describe(error, action: "调整音效")
      activation = nil
      return false
    }
  }
  // MARK: - 对比：按住听「没有为这首歌适配」的声音

  /// 当前生效的曲线快照（只读），给「这首歌的声音」摘要用。
  var currentSnapshot: EQSnapshot { snapshot }

  private var compareSaved: EQSnapshot?

  var isComparing: Bool { compareSaved != nil }

  /// 按住开始对比：把曲线临时压平。没有可对比的调整时返回 false，界面别装作在对比。
  @discardableResult
  func beginCompare() -> Bool {
    guard compareSaved == nil else { return true }
    let saved = snapshot
    let adapted = saved.gains.contains { abs($0) >= 0.5 } || !saved.apo.isEmpty || abs(preamp) >= 0.5
    guard adapted else { return false }
    compareSaved = saved
    _ = setEQ(
      Array(repeating: 0, count: 31), apo: "", origin: .manual,
      profile: saved.profile, source: "", announce: false)
    return true
  }

  /// 松手恢复原曲线；幂等，重复调用无副作用。
  func endCompare() {
    guard let saved = compareSaved else { return }
    compareSaved = nil
    _ = setEQ(
      saved.gains, apo: saved.apo, origin: saved.origin,
      profile: saved.profile, source: saved.source, announce: false)
  }

  @discardableResult private func applyEQ() -> Bool {
    do {
      preamp = try EQMath.configure(
        eq, correction: correction, gains: gains, apo: apo, bypassed: bypassed, rate: rate)
      refreshEnhancement()
      return true
    } catch {
      self.error = AudioFailure.describe(error, action: "调整音效")
      activation = nil
      return false
    }
  }
  private func refreshEnhancement() {
    let parsed = try? EQMath.parse(apo)
    let configured =
      gains.contains { abs($0) >= 0.001 }
      || (parsed?.1.contains { abs($0.gain) >= 0.001 } ?? false) || (parsed?.0 ?? 0) < -0.001
    let graphic = eq.bands.filter { !$0.bypass }.count
    let parametric = correction.bands.filter { !$0.bypass }.count
    enhancement = EnhancementState(
      configured: configured,
      enabled: !bypassed && (graphic + parametric > 0 || abs(preamp) >= 0.001), bypassed: bypassed,
      origin: snapshot.origin, profile: snapshot.profile, source: snapshot.source,
      graphicBands: graphic, correctionBands: parametric, preamp: preamp)
  }
  private func presentEffect(force: Bool = false) {
    guard !bypassed, force || snapshot != lastPresented else { return }
    let previousHadEffect =
      lastPresented.map { $0.gains.contains { abs($0) >= 0.001 } || !$0.apo.isEmpty } ?? false
    lastPresented = snapshot
    guard enhancement.enabled || previousHadEffect else { return }
    // This is a parameter illustration, not an acoustic measurement or a signal meter.
    var display = gains
    if let parsed = try? EQMath.parse(apo) {
      for filter in parsed.1 {
        for i in display.indices {
          let distance = log2(Double(EQMath.frequencies[i]) / filter.frequency)
          let width = max(0.15, 1 / filter.q)
          let weight: Double
          if filter.kind.hasPrefix("LS") {
            weight = 1 / (1 + exp(distance * 4))
          } else if filter.kind.hasPrefix("HS") {
            weight = 1 / (1 + exp(-distance * 4))
          } else {
            weight = exp(-0.5 * pow(distance / width, 2))
          }
          display[i] = max(-12, min(12, display[i] + Float(filter.gain * weight)))
        }
      }
    }
    activation = EffectActivation(state: enhancement, displayGains: display)
    effectRevision += 1
  }
  func dismissEffect(_ id: UUID) { if activation?.id == id { activation = nil } }
  func registerEffectSurface(_ id: UUID, priority: Int?) {
    effectSurfaces[id] = priority
    let top = effectSurfaces.max { lhs, rhs in
      lhs.value == rhs.value ? lhs.key.uuidString < rhs.key.uuidString : lhs.value < rhs.value
    }?.key
    if top != effectSurface { effectSurface = top }
  }
  func announceEffectOnce(_ id: UUID) -> Bool {
    guard announcedEffect != id else { return false }
    announcedEffect = id
    return true
  }
  func play(_ songs: [(Song, URL)], at: Int = 0, from: Double = 0, startPlaying: Bool = true) {
    guard songs.indices.contains(at) else { return }
    tick()
    flushListen()
    generation += 1
    node.stop()
    engine.stop()
    stopFallback()
    queue = songs
    index = at
    files = []
    queuedNext = false
    do {
      configureSession(activate: startPlaying)
      let file: AVAudioFile
      do {
        file = try AVAudioFile(forReading: songs[at].1)
      } catch {
        // 解码器不认这个容器：不要弹「播放失败」就结束，先用 AVPlayer 把它放出来。
        Diagnostics.log("AVAudioFile 打不开 \(songs[at].1.lastPathComponent)，转 AVPlayer 回退：\(error.localizedDescription)")
        startFallback(at: at, from: from, startPlaying: startPlaying)
        return
      }
      rate = file.processingFormat.sampleRate
      guard file.processingFormat.channelCount > 0, file.processingFormat.channelCount <= 8 else {
        throw AppFailure("不支持音频声道")
      }
      let fileDuration = Double(file.length) / rate
      let segmentStart = max(0, songs[at].0.segmentStart ?? 0)
      let boundary = min(songs[at].0.segmentEnd ?? fileDuration, fileDuration)
      guard boundary > segmentStart + 1 / rate else { throw AppFailure("音频片段范围无效") }
      engine.disconnectNodeOutput(node)
      engine.disconnectNodeOutput(eq)
      engine.disconnectNodeOutput(correction)
      engine.connect(node, to: eq, format: file.processingFormat)
      engine.connect(eq, to: correction, format: file.processingFormat)
      engine.connect(correction, to: engine.mainMixerNode, format: file.processingFormat)
      duration = boundary - segmentStart
      guard duration > 0, duration < 86400 else { throw AppFailure("音轨为空或超过 24 小时") }
      anchor = segmentStart + max(0, min(from, max(0, duration - 1 / rate)))
      timelineOrigin = segmentStart
      position = anchor - segmentStart
      lastPosition = position
      lastProgressReport = -100
      listened = 0
      song = songs[at].0
      files = [file]
      let start = AVAudioFramePosition(anchor * rate)
      let count = AVAudioFrameCount(max(0, (boundary - anchor) * rate))
      let token = generation
      node.scheduleSegment(
        file, startingFrame: start, frameCount: count, at: nil,
        completionCallbackType: .dataPlayedBack
      ) { [weak self] _ in Task { @MainActor in self?.finished(token: token) } }
      scheduleNext()
      applyEQ()
      installSpectrumTap()
      engine.prepare()
      if startPlaying {
        try engine.start()
        node.play()
      }
      playing = startPlaying
      hasLiveSpectrum = true
      error = ""
      refreshRoute()
      nowPlaying()
    } catch {
      playing = false
      self.error = AudioFailure.describe(error, action: "播放")
    }
  }
  /// 回退播放：AVPlayer 直出，不经过 31 段 EQ。
  /// 目的只有一个——解码器不认的本地文件也能播放、能进出队列。
  private func startFallback(at: Int, from: Double, startPlaying: Bool) {
    removeSpectrumTap()
    hasLiveSpectrum = false
    spectrum = Array(repeating: 0, count: 28)
    let url = queue[at].1
    let item = AVPlayerItem(url: url)
    let player = AVPlayer(playerItem: item)
    player.automaticallyWaitsToMinimizeStalling = false
    fallback = player
    index = at
    files = []
    queuedNext = false
    rate = 0
    anchor = 0
    timelineOrigin = 0
    position = max(0, from)
    lastPosition = position
    listened = 0
    lastProgressReport = -100
    song = queue[at].0
    duration = queue[at].0.duration
    let token = generation
    Task { [weak self] in
      guard let self else { return }
      if let value = try? await AVURLAsset(url: url).load(.duration) {
        let seconds = CMTimeGetSeconds(value)
        if seconds.isFinite, seconds > 0, token == self.generation {
          self.duration = seconds
          self.nowPlaying()
        }
      }
    }
    fallbackTimeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main
    ) { [weak self] time in
      let seconds = CMTimeGetSeconds(time)
      Task { @MainActor in self?.fallbackTick(seconds) }
    }
    fallbackEnd = NotificationCenter.default.addObserver(
      forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in self?.fallbackFinished() }
    }
    configureSession(activate: startPlaying)
    if from > 0 { player.seek(to: CMTime(seconds: from, preferredTimescale: 600)) }
    playing = startPlaying
    if startPlaying { player.play() }
    error = ""
    refreshRoute()
    nowPlaying()
  }
  private func fallbackTick(_ seconds: Double) {
    guard fallback != nil, playing, seconds.isFinite else { return }
    let next = max(0, duration > 0 ? min(duration, seconds) : seconds)
    let delta = next - lastPosition
    if delta.isFinite, delta > 0 { listened += delta }
    lastPosition = next
    position = next
    if let song, next - lastProgressReport >= 15 {
      lastProgressReport = next
      onProgress?(song, next, duration)
    }
    nowPlaying()
  }
  private func fallbackFinished() {
    guard fallback != nil else { return }
    flushListen()
    if index + 1 < queue.count {
      play(queue, at: index + 1)
    } else {
      playing = false
      position = duration
      stopFallback()
      nowPlaying()
    }
  }
  private func stopFallback() {
    if let observer = fallbackTimeObserver, let player = fallback {
      player.removeTimeObserver(observer)
    }
    fallbackTimeObserver = nil
    if let end = fallbackEnd { NotificationCenter.default.removeObserver(end) }
    fallbackEnd = nil
    fallback?.pause()
    fallback = nil
  }

  private func installSpectrumTap() {
    removeSpectrumTap()
    let mixer = engine.mainMixerNode
    let format = mixer.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { return }
    let analyzer = self.analyzer
    mixer.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
      guard let bands = analyzer.process(buffer) else { return }
      Task { @MainActor [weak self] in
        guard let self, self.playing else { return }
        self.spectrum = bands
      }
    }
    tapInstalled = true
  }

  private func removeSpectrumTap() {
    guard tapInstalled else { return }
    engine.mainMixerNode.removeTap(onBus: 0)
    tapInstalled = false
  }
  private func scheduleNext() {
    guard queue.indices.contains(index + 1), queue[index].0.segmentStart == nil,
      queue[index + 1].0.segmentStart == nil, files.count < 2,
      let next = try? AVAudioFile(forReading: queue[index + 1].1), let first = files.first,
      next.processingFormat.sampleRate == rate,
      next.processingFormat.channelCount == first.processingFormat.channelCount
    else { return }
    files.append(next)
    queuedNext = true
    let token = generation
    node.scheduleFile(next, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
      Task { @MainActor in self?.finished(token: token) }
    }
  }
  private func finished(token: Int) {
    guard token == generation, song != nil else { return }
    tick()
    flushListen()
    if queuedNext, index + 1 < queue.count {
      let prior = duration - anchor
      timelineOrigin += prior
      index += 1
      files.removeFirst()
      anchor = 0
      song = queue[index].0
      duration = Double(files[0].length) / rate
      position = 0
      lastPosition = 0
      listened = 0
      queuedNext = false
      scheduleNext()
      nowPlaying()
    } else if index + 1 < queue.count {
      play(queue, at: index + 1)
    } else {
      playing = false
      position = duration
      node.pause()
      engine.pause()
      spectrum = Array(repeating: 0, count: 28)
      nowPlaying()
    }
  }
  func pause() {
    tick()
    if let fallback {
      fallback.pause()
      let seconds = fallback.currentTime().seconds
      if seconds.isFinite { position = max(position, seconds) }
      playing = false
      if let song { onProgress?(song, position, duration) }
      flushListen()
      nowPlaying()
      return
    }
    node.pause()
    playing = false
    spectrum = Array(repeating: 0, count: 28)
    if let song { onProgress?(song, position, duration) }
    flushListen()
    nowPlaying()
  }
  func resume() {
    guard song != nil else { return }
    if let fallback {
      if duration > 0, position >= duration - 0.05 {
        play(queue, at: index)
        return
      }
      configureSession()
      fallback.play()
      playing = true
      lastPosition = position
      nowPlaying()
      return
    }
    if duration > 0, position >= duration - 1 / rate {
      play(queue, at: index)
      return
    }
    do {
      configureSession()
      if !engine.isRunning { try engine.start() }
      node.play()
      playing = true
      lastPosition = position
      nowPlaying()
    } catch { self.error = AudioFailure.describe(error, action: "恢复播放") }
  }
  func toggle() { if playing { pause() } else { resume() } }
  func seek(_ time: Double) {
    guard song != nil else { return }
    if let fallback {
      let target = max(0, duration > 0 ? min(duration, time) : time)
      fallback.seek(to: CMTime(seconds: target, preferredTimescale: 600))
      position = target
      lastPosition = target
      nowPlaying()
      return
    }
    let wasPlaying = playing
    play(queue, at: index, from: time, startPlaying: wasPlaying)
  }
  func next() {
    guard index + 1 < queue.count else { return }
    play(queue, at: index + 1)
  }
  func previous() { if position > 3 { seek(0) } else if index > 0 { play(queue, at: index - 1) } }
  func stop() {
    pause()
    generation += 1
    stopFallback()
    node.stop()
    engine.stop()
    song = nil
    position = 0
    duration = 0
    queue = []
    files = []
    nowPlaying()
  }
  private func flushListen() {
    if let song, listened > 0 { onListen?(song, listened) }
    listened = 0
  }
  private func tick() {
    guard playing, let render = node.lastRenderTime, let time = node.playerTime(forNodeTime: render)
    else { return }
    let next = max(
      0, min(duration, anchor + Double(time.sampleTime) / time.sampleRate - timelineOrigin))
    let delta = next - lastPosition
    if delta.isFinite, delta > 0, delta <= duration { listened += delta }
    lastPosition = next
    position = next
    if let song, next - lastProgressReport >= 15 {
      lastProgressReport = next
      onProgress?(song, next, duration)
    }
    nowPlaying()
  }
  private func routeChanged(_ notification: Notification) {
    let old = route
    refreshRoute()
    let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(
      AVAudioSession.RouteChangeReason.init(rawValue:))
    if reason == .oldDeviceUnavailable {
      pause()
    } else if old.uid != route.uid, playing {
      let q = queue
      let i = index
      let p = position
      play(q, at: i, from: p)
    }
  }
  private var resumeAfterInterruption = false
  private func interrupted(_ n: Notification) {
    guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: raw)
    else { return }
    if type == .began {
      resumeAfterInterruption = playing
      pause()
    } else {
      let options = AVAudioSession.InterruptionOptions(
        rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
      if resumeAfterInterruption && options.contains(.shouldResume) { resume() }
      resumeAfterInterruption = false
    }
  }
  func refreshMetadata(_ updated: Song) {
    if song?.id == updated.id { song = updated; nowPlaying() }
  }
  private func nowPlaying() {
    guard let song else {
      MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
      return
    }
    let artworkKey = song.artwork ?? ""
    if artworkKey != systemArtworkKey {
      systemArtworkKey = artworkKey; systemArtwork = nil
      if let url = artworkResolver?(song), let image = UIImage(contentsOfFile: url.path) {
        systemArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
      }
    }
    var information: [String: Any] = [
      MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist,
      MPMediaItemPropertyAlbumTitle: song.album, MPMediaItemPropertyPlaybackDuration: duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
    ]
    if let systemArtwork { information[MPMediaItemPropertyArtwork] = systemArtwork }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = information
  }
  private func remoteCommands() {
    let c = MPRemoteCommandCenter.shared()
    c.playCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.resume() }
      return .success
    }
    c.pauseCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.pause() }
      return .success
    }
    c.nextTrackCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.next() }
      return .success
    }
    c.previousTrackCommand.addTarget { [weak self] _ in
      Task { @MainActor in self?.previous() }
      return .success
    }
    c.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      Task { @MainActor in self?.seek(e.positionTime) }
      return .success
    }
  }
}

actor SoftwareBench {
  func run(gains: [Float], apo: String) throws -> BenchResult {
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let eq = AVAudioUnitEQ(numberOfBands: 31)
    let correction = AVAudioUnitEQ(numberOfBands: 16)
    let rate = 48000.0
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    engine.attach(node)
    engine.attach(eq)
    engine.attach(correction)
    engine.connect(node, to: eq, format: format)
    engine.connect(eq, to: correction, format: format)
    engine.connect(correction, to: engine.mainMixerNode, format: format)
    _ = try EQMath.configure(
      eq, correction: correction, gains: gains, apo: apo, bypassed: false, rate: rate)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    let frames = 48000 * 5
    let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    input.frameLength = AVAudioFrameCount(frames)
    for i in 0..<frames {
      let t = Double(i) / rate
      let sample = Float(
        (sin(2 * Double.pi * 60 * t) + sin(2 * Double.pi * 1000 * t) + sin(2 * Double.pi * 8000 * t))
          * 0.16)
      input.floatChannelData![0][i] = sample
      input.floatChannelData![1][i] = sample
    }
    node.scheduleBuffer(input)
    try engine.start()
    node.play()
    defer {
      node.stop()
      engine.stop()
      engine.disableManualRenderingMode()
    }
    let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
    let start = ProcessInfo.processInfo.systemUptime
    var rendered = 0
    var peak: Float = 0
    var sum: Double = 0
    var nonFinite = 0
    var clipped = 0
    var retries = 0
    while rendered < frames {
      let n = AVAudioFrameCount(min(4096, frames - rendered))
      let status = try engine.renderOffline(n, to: output)
      if status != .success {
        retries += 1
        guard retries < 100 else { throw AppFailure("离线渲染未完成") }
        continue
      }
      for c in 0..<2 {
        for i in 0..<Int(output.frameLength) {
          let v = output.floatChannelData![c][i]
          if !v.isFinite {
            nonFinite += 1
            continue
          }
          peak = max(peak, abs(v))
          sum += Double(v * v)
          if abs(v) >= 1 { clipped += 1 }
        }
      }
      rendered += Int(output.frameLength)
    }
    return BenchResult(
      frames: rendered, sampleRate: rate, seconds: ProcessInfo.processInfo.systemUptime - start,
      peak: peak, rms: Float(sqrt(sum / Double(rendered * 2))), nonFinite: nonFinite,
      clipped: clipped, profile: apo.isEmpty ? "31 段 EQ" : "图形 EQ + 参数校正")
  }
}

/// 实时音频频谱分析（AVAudioEngine 主混音节点 tap → vDSP FFT → 对数 28 段归一化能量）。
/// 全部数学运算在音频回调线程完成，按 ~30fps 节流后才把 28 个 Float 送回主线程。
private final class SpectrumAnalyzer: @unchecked Sendable {
  private let n = 1024
  private let log2n: vDSP_Length = 10
  private let bands: Int
  private let setup: FFTSetup?
  private let window: [Float]
  private var smoothed: [Float]
  private var lastEmit: CFAbsoluteTime = 0

  init(bands: Int) {
    self.bands = bands
    self.setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
    var w = [Float](repeating: 0, count: 1024)
    vDSP_hann_window(&w, vDSP_Length(1024), Int32(vDSP_HANN_NORM))
    self.window = w
    self.smoothed = [Float](repeating: 0, count: bands)
  }

  deinit {
    if let setup { vDSP_destroy_fftsetup(setup) }
  }

  func process(_ buffer: AVAudioPCMBuffer) -> [Float]? {
    let now = CFAbsoluteTimeGetCurrent()
    guard now - lastEmit >= 1.0 / 32.0 else { return nil }
    guard let setup, let ch0 = buffer.floatChannelData?[0] else { return nil }
    let count = min(Int(buffer.frameLength), n)
    guard count >= 256 else { return nil }
    lastEmit = now

    var samples = [Float](repeating: 0, count: n)
    let channels = Int(buffer.format.channelCount)
    if channels >= 2, let ch1 = buffer.floatChannelData?[1] {
      for i in 0..<count { samples[i] = 0.5 * (ch0[i] + ch1[i]) * window[i] }
    } else {
      for i in 0..<count { samples[i] = ch0[i] * window[i] }
    }

    let half = n / 2
    var real = [Float](repeating: 0, count: half)
    var imag = [Float](repeating: 0, count: half)
    var magnitudes = [Float](repeating: 0, count: half)
    real.withUnsafeMutableBufferPointer { rPtr in
      imag.withUnsafeMutableBufferPointer { iPtr in
        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
        samples.withUnsafeBufferPointer { sPtr in
          sPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cPtr in
            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(half))
          }
        }
        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, &magnitudes, 1, vDSP_Length(half))
      }
    }

    let sr = max(8000.0, buffer.format.sampleRate)
    let minFreq = 36.0
    let maxFreq = min(14000.0, sr * 0.45)
    let ratio = maxFreq / minFreq
    let binHz = sr / Double(n)
    var out = [Float](repeating: 0, count: bands)
    for b in 0..<bands {
      let f0 = minFreq * pow(ratio, Double(b) / Double(bands))
      let f1 = minFreq * pow(ratio, Double(b + 1) / Double(bands))
      let i0 = max(1, min(half - 1, Int(floor(f0 / binHz))))
      let i1 = max(i0 + 1, min(half, Int(ceil(f1 / binHz))))
      var peak: Float = 0
      for i in i0..<i1 { if magnitudes[i] > peak { peak = magnitudes[i] } }
      let db = 10.0 * log10f(max(peak / Float(n * n), 1e-9))
      let norm = max(0, min(1, (db + 62.0) / 52.0))
      let prev = smoothed[b]
      let next = norm > prev ? prev + (norm - prev) * 0.55 : prev + (norm - prev) * 0.24
      smoothed[b] = next
      out[b] = next
    }
    return out
  }
}
