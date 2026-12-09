import SwiftUI

/// 「调音」Tab：顶部直接呈现紧凑三段切换（对话 / 曲线 / 记录），去掉浪费空间的大标题，
/// 彻底避免顶部遮挡，并让交互控件成为首屏主角。
struct TuningHubView: View {
  @EnvironmentObject var store: MobileStore
  @EnvironmentObject var player: MobilePlayer
  @State private var segment = Self.e2eInitialSegment

  private static var e2eInitialSegment: Int {
    #if DEBUG
      return Int(ProcessInfo.processInfo.environment["AWAKE_E2E_SEGMENT"] ?? "") ?? 0
    #else
      return 0
    #endif
  }

  private var names: [String] { ["调音", "曲线", "记录"] }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: DS.Space.xs) {
        segments
        if store.busy { ProgressView().controlSize(.small) }
      }
      .padding(.horizontal, DS.Space.page)
      .padding(.top, DS.Space.s)
      .padding(.bottom, DS.Space.s)

      Group {
        switch segment {
        case 0: TuneSheet(embedded: true)
        case 1: SoundView()
        default: LabView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .appSurface()
    .toolbar(.hidden, for: .navigationBar)
  }

  private var segments: some View {
    HStack(spacing: 3) {
      ForEach(names.indices, id: \.self) { index in
        let active = segment == index
        Button {
          withAnimation(.easeOut(duration: DS.Motion.quick)) { segment = index }
        } label: {
          Text(names[index])
            .font(.footnote.weight(active ? .semibold : .regular))
            .frame(maxWidth: .infinity, minHeight: 34)
            .foregroundStyle(
              active
                ? Color(hex: store.state.skin.colors.bg)
                : Color(hex: store.state.skin.colors.muted))
            .background(
              Capsule().fill(
                active ? Color(hex: store.state.skin.colors.text) : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tuningSegment-\(index)")
        .accessibilityAddTraits(active ? .isSelected : [])
      }
    }
    .padding(3)
    .background(Capsule().fill(Color(hex: store.state.skin.colors.surface)))
    .overlay(Capsule().stroke(Color(hex: store.state.skin.colors.border), lineWidth: 0.6))
  }
}
