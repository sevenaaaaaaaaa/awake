import SwiftUI

/// 一句话调音 + 可视化曲线直调：既作为「调音」Tab 首屏，也作为播放页的调音弹窗。
struct TuneSheet: View {
  @EnvironmentObject var store: MobileStore
  @EnvironmentObject var player: MobilePlayer
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @State private var busy = false
  @State private var note = ""
  @State private var proposals: [TuningProposal] = []
  @State private var selected = 0
  @State private var previous: EQSnapshot?
  @State private var previousCurve: SongCurve?
  @State private var curveSongID: String?
  @State private var historyOpen = false
  @State private var modeID = TuningModes.balance.id
  @State private var liveGains: [Float] = Array(repeating: 0, count: 31)

  var embedded = false

  private var aiReady: Bool {
    !store.state.curatorModel.isEmpty && store.state.curatorURL == store.state.curatorCredentialEndpoint
  }
  private var current: TuningProposal? {
    proposals.indices.contains(selected) ? proposals[selected] : nil
  }
  private var accent: Color { Color(hex: store.state.skin.colors.accent) }
  private var muted: Color { Color(hex: store.state.skin.colors.muted) }
  private var surface: Color { Color(hex: store.state.skin.colors.surface) }
  private var border: Color { Color(hex: store.state.skin.colors.border) }

  private struct QuickStyle: Identifiable {
    let id: String
    let label: String
    let phrase: String?
  }

  private let quickStyles: [QuickStyle] = [
    .init(id: "flat", label: "原声", phrase: nil),
    .init(id: "vocal", label: "人声靠前", phrase: "人声再靠前一点"),
    .init(id: "warm", label: "更温暖", phrase: "声音温暖柔和一点"),
    .init(id: "bright", label: "更清亮", phrase: "高频更通透亮一点"),
    .init(id: "tight", label: "低频收紧", phrase: "低频别那么糊，收紧一点"),
  ]

  var body: some View {
    if embedded {
      content
    } else {
      NavigationStack {
        content
          .appSurface()
          .navigationTitle("调音")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .topBarLeading) {
              Button("历史") { historyOpen = true }
            }
            ToolbarItem(placement: .confirmationAction) {
              Button("完成") { dismiss() }
            }
          }
      }
    }
  }

  private var historySheet: some View {
    TuningHistoryView(songID: player.song?.id)
      .environmentObject(store).environmentObject(player)
  }

  private var content: some View {
    ScrollView(showsIndicators: false) {
      VStack(alignment: .leading, spacing: DS.Space.m) {
        curveCard
        promptCard
        if !proposals.isEmpty {
          proposalCard
        }
        modeStrip
        AwakeCard {
          Button {
            historyOpen = true
          } label: {
            AwakeRow(
              icon: "clock.arrow.circlepath",
              title: "调音记录与回滚",
              status: "\(store.state.tuningLog?.count ?? 0) 条")
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("openTuningHistory")
        }
      }
      .padding(.horizontal, DS.Space.page)
      .padding(.vertical, DS.Space.xs)
    }
    .contentMargins(.bottom, 120, for: .scrollContent)
    .onAppear { liveGains = player.currentSnapshot.gains }
    .onChange(of: player.effectRevision) { _, _ in liveGains = player.currentSnapshot.gains }
    .sheet(isPresented: $historyOpen) { historySheet }
  }

  /// 首屏可视化曲线卡：直接拖曲线 + 一键快捷风格 + 旁路开关。
  private var curveCard: some View {
    AwakeCard {
      VStack(alignment: .leading, spacing: DS.Space.s) {
        HStack {
          HStack(spacing: 6) {
            Image(systemName: "headphones")
              .font(.footnote)
              .foregroundStyle(accent)
            Text(PlayerFormat.routeName(player.route.name, transport: player.route.transport))
              .font(.subheadline.weight(.semibold))
              .lineLimit(1)
          }
          Spacer()
          Button {
            player.bypassed.toggle()
          } label: {
            Text(player.bypassed ? "原声直出" : "EQ 生效中")
              .font(.caption.weight(.medium))
              .foregroundStyle(player.bypassed ? muted : accent)
              .padding(.horizontal, 10)
              .padding(.vertical, 5)
              .background(Capsule().fill(Color(hex: store.state.skin.colors.raised)))
          }
          .buttonStyle(.plain)
        }

        EQChart(
          gains: liveGains,
          onEdit: { band, gain in
            guard liveGains.indices.contains(band) else { return }
            liveGains[band] = gain
          },
          onEditEnd: {
            store.setChainGains(liveGains, route: player.route.uid)
            _ = player.setEQ(liveGains, apo: player.currentSnapshot.apo, origin: .manual, announce: false)
          }
        )
        .frame(height: 112)

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: DS.Space.xs) {
            ForEach(quickStyles) { style in
              Button {
                applyQuickStyle(style)
              } label: {
                Text(style.label)
                  .font(.caption.weight(.medium))
                  .foregroundStyle(Color(hex: store.state.skin.colors.text))
                  .padding(.horizontal, 12)
                  .padding(.vertical, 7)
                  .background(Capsule().fill(Color(hex: store.state.skin.colors.raised)))
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }
  }

  /// 一句话调音卡：紧凑输入 + 常用短语 + 单一主按钮。
  private var promptCard: some View {
    AwakeCard {
      VStack(alignment: .leading, spacing: DS.Space.s) {
        HStack {
          Text("一句话调音")
            .font(.subheadline.weight(.semibold))
          Spacer()
          Text(aiReady ? "AI 已就绪" : "本地规则")
            .font(.caption2)
            .foregroundStyle(muted)
        }

        TextField("例如：人声更靠前，低频别太糊", text: $text, axis: .vertical)
          .lineLimit(1...3)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .background(
            RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous)
              .fill(Color(hex: store.state.skin.colors.raised)))

        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: DS.Space.xs) {
            ForEach(SoundTuning.phrases, id: \.self) { phrase in
              Button {
                text = phrase
              } label: {
                Text(phrase)
                  .font(.caption)
                  .foregroundStyle(muted)
                  .padding(.horizontal, 10)
                  .padding(.vertical, 6)
                  .background(
                    Capsule().stroke(border, lineWidth: 0.6))
              }
              .buttonStyle(.plain)
            }
          }
        }

        Button {
          Task { await tune() }
        } label: {
          HStack(spacing: 8) {
            if busy { ProgressView().controlSize(.small) }
            Text(busy ? "正在生成方案…" : (aiReady ? "AI 生成调音方案" : "按规则微调"))
              .font(.subheadline.weight(.semibold))
          }
          .frame(maxWidth: .infinity, minHeight: 44)
          .foregroundStyle(Color(hex: store.state.skin.colors.bg))
          .background(Capsule().fill(Color(hex: store.state.skin.colors.text)))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("runTuning")
        .disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        if !note.isEmpty {
          Text(note)
            .font(.caption)
            .foregroundStyle(muted)
        }
      }
    }
  }

  private var proposalCard: some View {
    AwakeCard {
      VStack(alignment: .leading, spacing: DS.Space.s) {
        if proposals.count > 1 {
          Picker("候选", selection: $selected) {
            ForEach(proposals.indices, id: \.self) { index in
              Text("方案 \(index + 1)").tag(index)
            }
          }
          .pickerStyle(.segmented)
        }
        if let proposal = current {
          EQChart(gains: proposal.gains)
            .frame(height: 80)
          if !proposal.why.isEmpty {
            Text(proposal.why)
              .font(.caption)
              .foregroundStyle(muted)
          }
          HStack(spacing: DS.Space.s) {
            Button {
              apply(proposal)
            } label: {
              Text("应用此方案")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(Color(hex: store.state.skin.colors.bg))
                .background(Capsule().fill(accent))
            }
            .buttonStyle(.plain)

            if previous != nil {
              Button("撤销", role: .destructive) { undo() }
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
            }
          }
        }
      }
    }
  }

  private var modeStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: DS.Space.xs) {
        ForEach(TuningModes.all) { mode in
          let active = mode.id == modeID
          Button {
            modeID = mode.id
          } label: {
            Text(mode.name)
              .font(.caption.weight(active ? .semibold : .regular))
              .foregroundStyle(
                active ? Color(hex: store.state.skin.colors.bg) : Color(hex: store.state.skin.colors.text))
              .padding(.horizontal, 12)
              .padding(.vertical, 8)
              .background(Capsule().fill(active ? Color(hex: store.state.skin.colors.text) : surface))
              .overlay(Capsule().stroke(active ? .clear : border, lineWidth: 0.6))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("tuningMode_" + mode.id)
          .accessibilityAddTraits(active ? .isSelected : [])
        }
      }
    }
  }

  @MainActor
  private func applyQuickStyle(_ style: QuickStyle) {
    if let phrase = style.phrase {
      text = phrase
      let mode = TuningModes.mode(modeID)
      if let local = SoundTuning.local(phrase, mode: mode, from: Array(repeating: 0, count: 31)) {
        apply(local)
        liveGains = local.gains
      }
    } else {
      let flat = Array(repeating: Float(0), count: 31)
      previous = player.currentSnapshot
      _ = player.setEQ(flat, apo: "", origin: .manual, source: "恢复原声", announce: false)
      store.setChainGains(flat, route: player.route.uid)
      liveGains = flat
      note = "已恢复原声平直曲线。"
    }
  }

  @MainActor
  private func tune() async {
    busy = true
    note = ""
    proposals = []
    selected = 0
    defer { busy = false }
    let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let currentGains = player.currentSnapshot.gains
    let mode = TuningModes.mode(modeID)
    if aiReady {
      do {
        proposals = try await SoundTuning.agentCandidates(
          request, mode: mode, from: currentGains, store: store)
        note = "已生成 \(proposals.count) 条方案，点击下方应用。"
        return
      } catch {
        note = "AI 暂不可用（\(error.localizedDescription)），已切回本地规则。"
      }
    }
    if let local = SoundTuning.local(request, mode: mode, from: currentGains) {
      proposals = [local]
    } else if note.isEmpty {
      note = "可以试试：人声靠前 / 低频收紧 / 更清亮 / 太吵。"
    }
  }

  @MainActor
  private func apply(_ proposal: TuningProposal) {
    let snapshot = player.currentSnapshot
    previous = snapshot
    let ok = player.setEQ(
      proposal.gains, apo: snapshot.apo,
      origin: proposal.source == "AI" ? .ai : .manual,
      profile: snapshot.profile,
      source: proposal.source == "AI" ? "一句话调音：" + text : "本地规则：" + text,
      announce: false)
    guard ok else {
      note = "应用失败，曲线保持原样。"
      return
    }
    liveGains = proposal.gains
    if let song = player.song {
      curveSongID = song.id
      previousCurve = store.songCurve(song.id)
      store.rememberCurve(
        player.currentSnapshot, for: song.id,
        label: proposal.source == "AI" ? "一句话调音" : "本地规则",
        basis: "耳机：\(player.route.name) · \(proposal.source) · \(text)",
        detail: CurveBasis.make(
          headphone: player.route.name, song: song,
          trigger: "\(proposal.source)：\(text)", prior: store.priorDescription))
      store.logTuning(
        song: song, request: text, source: proposal.source, lines: proposal.lines,
        before: snapshot.gains, after: proposal.gains)
      note = "已应用并记住这首歌的曲线。"
    } else {
      note = "已应用当前方案。"
    }
  }

  @MainActor
  private func undo() {
    guard let snapshot = previous else { return }
    _ = player.setEQ(
      snapshot.gains, apo: snapshot.apo, origin: snapshot.origin,
      profile: snapshot.profile, source: snapshot.source, announce: false)
    liveGains = snapshot.gains
    if let songID = curveSongID {
      if let saved = previousCurve {
        var map = store.state.songCurves ?? [:]
        map[songID] = saved
        store.state.songCurves = map
        store.save()
      } else {
        store.forgetCurve(songID)
      }
    }
    previous = nil
    previousCurve = nil
    curveSongID = nil
    proposals = []
    note = "已撤销。"
  }
}
