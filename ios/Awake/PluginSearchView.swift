import SwiftUI

/// 在线音乐搜索页：支持多插件切换、点击即播（自动解析直链并缓冲）、一键入库。
struct PluginSearchView: View {
  let plugin: InstalledPlugin
  @EnvironmentObject var store: MobileStore
  @EnvironmentObject var player: MobilePlayer
  @ObservedObject private var library = PluginLibrary.shared
  @State private var activePluginID: String
  @State private var query = ""
  @State private var hits: [PluginHit] = []
  @State private var busy = false
  @State private var playingHitID: String?
  @State private var note = ""

  init(plugin: InstalledPlugin) {
    self.plugin = plugin
    _activePluginID = State(initialValue: plugin.id)
  }

  private var activePlugin: InstalledPlugin {
    library.plugins.first(where: { $0.id == activePluginID }) ?? plugin
  }

  private var accent: Color { Color(hex: store.state.skin.colors.accent) }
  private var muted: Color { Color(hex: store.state.skin.colors.muted) }
  private var surface: Color { Color(hex: store.state.skin.colors.surface) }
  private var border: Color { Color(hex: store.state.skin.colors.border) }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: DS.Space.m) {
        if library.plugins.count > 1 {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Space.xs) {
              ForEach(library.plugins) { item in
                let selected = item.id == activePlugin.id
                Button {
                  activePluginID = item.id
                  if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Task { await run() }
                  }
                } label: {
                  Text(item.name)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color(hex: store.state.skin.colors.bg) : .primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                      Capsule().fill(selected ? accent : surface)
                    )
                    .overlay(
                      Capsule().stroke(selected ? .clear : border, lineWidth: 0.6)
                    )
                }
                .buttonStyle(.plain)
              }
            }
          }
        }

        HStack(spacing: DS.Space.xs) {
          HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
              .font(.footnote)
              .foregroundStyle(muted)
            TextField("搜索歌名或艺人", text: $query)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .submitLabel(.search)
              .onSubmit { Task { await run() } }
              .accessibilityIdentifier("pluginQuery")
            if !query.isEmpty {
              Button {
                query = ""
                hits = []
                note = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
                  .font(.footnote)
                  .foregroundStyle(muted)
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 12)
          .frame(height: 44)
          .background(RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous).fill(surface))
          .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous)
              .stroke(border, lineWidth: 0.6))

          Button {
            Task { await run() }
          } label: {
            Text(busy ? "…" : "搜索")
              .font(.subheadline.weight(.medium))
              .foregroundStyle(Color(hex: store.state.skin.colors.bg))
              .padding(.horizontal, 16)
              .frame(height: 44)
              .background(RoundedRectangle(cornerRadius: DS.Radius.m, style: .continuous).fill(accent))
          }
          .buttonStyle(.plain)
          .disabled(busy || query.trimmingCharacters(in: .whitespaces).isEmpty)
          .accessibilityIdentifier("pluginSearch")
        }

        if !note.isEmpty {
          Text(note)
            .font(.caption)
            .foregroundStyle(muted)
        }

        if busy {
          HStack(spacing: 10) {
            ProgressView()
            Text("正在向 \(activePlugin.name) 搜索…")
              .font(.footnote)
              .foregroundStyle(muted)
          }
          .frame(maxWidth: .infinity, alignment: .center)
          .padding(.vertical, DS.Space.xl)
        } else if hits.isEmpty {
          AwakeEmptyState(
            icon: "magnifyingglass",
            title: "搜一首在线音乐",
            message: "输入歌名或艺人后点击结果即可直接播放，也可单独收藏进曲库。"
          )
          .padding(.top, DS.Space.m)
        } else {
          AwakeSectionTitle(title: "搜索结果", status: "\(hits.count) 首")
          AwakeCard {
            VStack(spacing: 0) {
              ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                hitRow(hit)
                if index < hits.count - 1 {
                  Divider().opacity(0.4).padding(.leading, 56)
                }
              }
            }
          }
        }
      }
      .padding(.horizontal, DS.Space.page)
      .padding(.vertical, DS.Space.m)
    }
    .contentMargins(.bottom, 120, for: .scrollContent)
    .appSurface()
    .navigationTitle(activePlugin.name)
    .onAppear { library.loadIfNeeded() }
  }

  private func hitRow(_ hit: PluginHit) -> some View {
    let saved = isSaved(hit)
    let isLoading = playingHitID == hit.id
    return HStack(spacing: DS.Space.s) {
      Button {
        Task { await playHit(hit) }
      } label: {
        HStack(spacing: DS.Space.s) {
          hitCover(hit)
          VStack(alignment: .leading, spacing: 2) {
            Text(hit.title)
              .font(.subheadline.weight(.medium))
              .foregroundStyle(.primary)
              .lineLimit(1)
            Text(
              [hit.artist, hit.album].filter { !$0.isEmpty }.joined(separator: " · ")
            )
            .font(.caption)
            .foregroundStyle(muted)
            .lineLimit(1)
          }
          Spacer(minLength: DS.Space.xs)
          if isLoading {
            ProgressView().controlSize(.small)
          }
        }
        .frame(minHeight: DS.hit)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(playingHitID != nil)

      Button {
        _ = ensureSaved(hit)
      } label: {
        Image(systemName: saved ? "checkmark.circle.fill" : "plus.circle")
          .font(.body)
          .foregroundStyle(saved ? accent : muted)
          .frame(width: 36, height: DS.hit)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(saved ? "已在曲库" : "入库")
    }
  }

  @ViewBuilder private func hitCover(_ hit: PluginHit) -> some View {
    if let url = URL(string: hit.artwork),
      let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https"
    {
      AsyncImage(url: url) { phase in
        switch phase {
        case .success(let img):
          img.resizable().scaledToFill()
        default:
          Cover(title: hit.title, size: 44)
        }
      }
      .frame(width: 44, height: 44)
      .clipShape(RoundedRectangle(cornerRadius: DS.Radius.s, style: .continuous))
    } else {
      Cover(title: hit.title, size: 44)
    }
  }

  private func isSaved(_ hit: PluginHit) -> Bool {
    store.state.songs.contains(where: { $0.sourceID == activePlugin.id && $0.locator == hit.rawJSON })
  }

  @MainActor
  private func run() async {
    let trimmed = query.trimmingCharacters(in: .whitespaces)
    guard !trimmed.isEmpty else { return }
    busy = true
    note = ""
    hits = []
    defer { busy = false }
    do {
      guard let code = PluginLibrary.shared.code(for: activePlugin.id) else {
        throw AppFailure("插件文件不见了，请重新导入")
      }
      let result = try await PluginSandbox.shared.search(
        code: code, query: trimmed, page: 1)
      hits = result
      note = result.isEmpty ? "插件没有返回结果，换个关键词或切换插件试试" : ""
    } catch {
      note = "搜索失败：" + error.localizedDescription
    }
  }

  @MainActor
  private func ensureSaved(_ hit: PluginHit) -> Song {
    if let existing = store.state.songs.first(where: {
      $0.sourceID == activePlugin.id && $0.locator == hit.rawJSON
    }) {
      return existing
    }
    var song = Song(title: hit.title)
    song.artist = hit.artist.isEmpty ? "未知艺人" : hit.artist
    song.album = hit.album
    song.duration = hit.duration
    song.sourceID = activePlugin.id
    song.locator = hit.rawJSON
    song.origin = "plugin"
    song.addedAt = Date()
    store.state.songs.append(song)
    store.save()
    note = "已加入曲库《\(hit.title)》"
    return song
  }

  @MainActor
  private func playHit(_ hit: PluginHit) async {
    playingHitID = hit.id
    defer { playingHitID = nil }
    let song = ensureSaved(hit)
    await playSong(song, store: store, player: player)
  }
}
