import Foundation

/// 音频标签的字节级解析：MP3 的 ID3v2 与 FLAC 的 metadata blocks。
///
/// 为什么不用 AVFoundation：`AVURLAsset.metadata` 对 MP3 的 USLT（歌词）帧
/// 通常不给出 identifier（为 nil）也不给 stringValue，上面的 identifier 匹配
/// 几乎永远落空——用户看到的就是「歌词全部没有识别出来」。封面同理：
/// APIC 的第一帧可能是艺人照/背面，真正的前封面（picture type 3）要自己挑；
/// FLAC 的 METADATA_BLOCK_PICTURE AVFoundation 经常整个不暴露。
///
/// 只做字节解析，不碰 UI：纯函数，可在 macOS 上单独编译跑断言
/// （与 LibraryImport.swift 同一套 harness 约定）。
enum TagBytes {
  struct Result {
    var lyrics: String?
    /// 前封面原始图片字节（jpg/png/flac-picture 原样）。
    var frontCover: Data?
  }

  /// 读取上限内的文件头解析标签。`data` 建议是文件前 8 MB（大 APIC 也够）。
  static func parse(_ data: Data) -> Result {
    if data.count >= 4, data.prefix(4) == Data("fLaC".utf8) {
      return parseFLAC(data)
    }
    if data.count >= 10, data.prefix(3) == Data("ID3".utf8) {
      return parseID3v2(data)
    }
    return Result(lyrics: nil, frontCover: nil)
  }

  // MARK: - ID3v2

  /// syncsafe 整数：4 字节，每字节只用低 7 位。
  private static func syncsafe(_ b: [UInt8]) -> Int {
    guard b.count == 4 else { return 0 }
    return (Int(b[0]) << 21) | (Int(b[1]) << 14) | (Int(b[2]) << 7) | Int(b[3])
  }

  private static func u32big(_ b: [UInt8]) -> Int {
    guard b.count == 4 else { return 0 }
    return (Int(b[0]) << 24) | (Int(b[1]) << 16) | (Int(b[2]) << 8) | Int(b[3])
  }

  /// 去掉 ID3v2.2/2.3 全局 unsynchronisation（0xFF 0x00 → 0xFF）。
  private static func deUnsync(_ body: [UInt8]) -> [UInt8] {
    var out: [UInt8] = []
    out.reserveCapacity(body.count)
    var index = 0
    while index < body.count {
      let byte = body[index]
      out.append(byte)
      if byte == 0xFF, index + 1 < body.count, body[index + 1] == 0x00 {
        index += 1
      }
      index += 1
    }
    return out
  }

  private static func parseID3v2(_ data: Data) -> Result {
    let bytes = [UInt8](data.prefix(16 * 1024 * 1024))
    guard bytes.count >= 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else {
      return Result(lyrics: nil, frontCover: nil)
    }
    let major = Int(bytes[3])
    let flags = bytes[5]
    let tagSize = syncsafe([bytes[6], bytes[7], bytes[8], bytes[9]])
    guard tagSize > 0, 10 + tagSize <= bytes.count else {
      return Result(lyrics: nil, frontCover: nil)
    }
    var body = Array(bytes[10..<(10 + tagSize)])
    if flags & 0x80 != 0, major < 4 { body = deUnsync(body) }
    var offset = 0
    if flags & 0x40 != 0 {
      // 扩展头：v2.4 的 size 字段含自身，v2.3 是 4 字节普通整数 + 4 字节 size。
      if major == 4, body.count >= 4 {
        offset += syncsafe(Array(body[0..<4]))
      } else if body.count >= 4 {
        offset += 4 + u32big(Array(body[0..<4]))
      }
    }
    var lyrics: String?
    var firstCover: Data?
    var frontCover: Data?

    func take(_ count: Int) -> ArraySlice<UInt8> {
      let end = min(offset + count, body.count)
      let slice = body[offset..<end]
      offset = end
      return slice
    }

    while offset + 10 <= body.count {
      let isV22 = major == 2
      let idLength = isV22 ? 3 : 4
      let idBytes = Array(body[offset..<(offset + idLength)])
      guard idBytes.allSatisfy({ ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x30 && $0 <= 0x39) }) else {
        break // 帧头非法：通常已经到 padding
      }
      let id = String(bytes: idBytes, encoding: .ascii) ?? ""
      offset += idLength
      var size: Int
      if isV22 {
        size = u32big([0, body[offset], body[offset + 1], body[offset + 2]])
        offset += 3
      } else if major == 4 {
        size = syncsafe(Array(body[offset..<(offset + 4)]))
        offset += 4 + 2
      } else {
        size = u32big(Array(body[offset..<(offset + 4)]))
        offset += 4 + 2
      }
      guard size > 0, offset + size <= body.count else { break }
      let frame = body[offset..<(offset + size)]
      defer { offset += size }

      if id == "USLT" || id == "ULT" {
        if lyrics == nil, let text = parseUSLT(frame) { lyrics = text }
      } else if id == "APIC" || id == "PIC" {
        if let picture = parseAPIC(frame, v22: isV22, knownFront: frontCover != nil) {
          if picture.type == 3 { frontCover = frontCover ?? picture.data }
          if firstCover == nil { firstCover = picture.data }
        }
      }
    }
    return Result(lyrics: lyrics, frontCover: frontCover ?? firstCover)
  }

  /// USLT 帧体：enc(1) + language(3) + descriptor(enc 终止) + text(enc)。
  private static func parseUSLT(_ frame: ArraySlice<UInt8>) -> String? {
    var b = frame
    guard let first = b.first else { return nil }
    b = b.dropFirst()
    guard b.count > 3 else { return nil }
    b = b.dropFirst(3) // language
    b = skipTerminator(b, encoding: first)
    return decodeText(b, encoding: first)
  }

  /// APIC/PIC 帧体。返回（picture type, 图片字节）。
  private static func parseAPIC(
    _ frame: ArraySlice<UInt8>, v22: Bool, knownFront: Bool
  ) -> (type: UInt8, data: Data)? {
    var b = frame
    guard let first = b.first else { return nil }
    b = b.dropFirst()
    if v22 {
      guard b.count > 3 else { return nil }
      b = b.dropFirst(3) // v2.2 的图片格式是 3 字节（"JPG"/"PNG"）
    } else {
      // mime：latin1 空终止
      guard let zero = b.firstIndex(of: 0) else { return nil }
      b = b[(b.index(after: zero))...]
    }
    guard let type = b.first else { return nil }
    b = b.dropFirst()
    // 已经拿到前封面时，非 type 3 的帧不值得再解码
    if knownFront, type != 3 { return nil }
    b = skipTerminator(b, encoding: first)
    guard !b.isEmpty else { return nil }
    return (type, Data(b))
  }

  /// 跳过「编码对应的终止符」：latin1/utf8 是 1 字节 0，UTF-16 是 2 字节 0。
  private static func skipTerminator(_ slice: ArraySlice<UInt8>, encoding: UInt8) -> ArraySlice<UInt8> {
    let b = Array(slice)
    let wide = encoding == 1 || encoding == 2
    var index = 0
    while index + (wide ? 2 : 1) <= b.count {
      if wide {
        if b[index] == 0, b[index + 1] == 0 { return Array(b[(index + 2)...])[...] }
        index += 2
      } else {
        if b[index] == 0 { return Array(b[(index + 1)...])[...] }
        index += 1
      }
    }
    return Array(b)[...]
  }

  private static func decodeText(_ b: ArraySlice<UInt8>, encoding: UInt8) -> String? {
    let bytes = Array(b)
    switch encoding {
    case 1:
      // UTF-16 带 BOM；没有 BOM 时按本机端序兜底（罕见）。
      if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
        return String(bytes: bytes, encoding: .utf16BigEndian)
      }
      if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
        return String(bytes: bytes, encoding: .utf16LittleEndian)
      }
      return String(bytes: bytes, encoding: .utf16)
    case 2:
      return String(bytes: bytes, encoding: .utf16BigEndian)
    default:
      // latin1 / utf8 都先按 utf8 试，失败再按 latin1 兜。
      return String(bytes: bytes, encoding: .utf8)
        ?? String(bytes: bytes, encoding: .isoLatin1)
    }
  }

  // MARK: - FLAC

  private static func parseFLAC(_ data: Data) -> Result {
    let bytes = [UInt8](data.prefix(16 * 1024 * 1024))
    guard bytes.count >= 8 else { return Result(lyrics: nil, frontCover: nil) }
    var offset = 4 // "fLaC"
    var lyrics: String?
    var firstCover: Data?
    var frontCover: Data?

    while offset + 4 <= bytes.count {
      let header = bytes[offset]
      let last = header & 0x80 != 0
      let type = Int(header & 0x7F)
      let length = Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
      offset += 4
      guard offset + length <= bytes.count else { break }
      let body = bytes[offset..<(offset + length)]
      defer { offset += length }

      if type == 4 { // VORBIS_COMMENT：全是小端整数
        if lyrics == nil { lyrics = vorbisLyrics(Array(body)) }
      } else if type == 6 { // PICTURE
        if let picture = flacPicture(Array(body)) {
          if picture.type == 3 { frontCover = frontCover ?? picture.data }
          if firstCover == nil { firstCover = picture.data }
        }
      }
      if last { break }
    }
    return Result(lyrics: lyrics, frontCover: frontCover ?? firstCover)
  }

  private static func le32(_ b: [UInt8], _ at: Int) -> Int {
    guard at + 4 <= b.count else { return 0 }
    return Int(b[at]) | Int(b[at + 1]) << 8 | Int(b[at + 2]) << 16 | Int(b[at + 3]) << 24
  }

  private static func vorbisLyrics(_ body: [UInt8]) -> String? {
    guard body.count >= 8 else { return nil }
    let vendorLen = le32(body, 0)
    var offset = 4 + vendorLen
    guard offset + 4 <= body.count else { return nil }
    let count = le32(body, offset)
    offset += 4
    var lyrics: String?
    for _ in 0..<count {
      guard offset + 4 <= body.count else { break }
      let length = le32(body, offset)
      offset += 4
      guard length > 0, offset + length <= body.count else { break }
      let entry = String(bytes: body[offset..<(offset + length)], encoding: .utf8) ?? ""
      offset += length
      let upper = entry.uppercased()
      if lyrics == nil, upper.hasPrefix("LYRICS=") {
        lyrics = String(entry.dropFirst("LYRICS=".count))
      } else if lyrics == nil, upper.hasPrefix("UNSYNCEDLYRICS=") {
        lyrics = String(entry.dropFirst("UNSYNCEDLYRICS=".count))
      }
    }
    return lyrics
  }

  private static func flacPicture(_ body: [UInt8]) -> (type: Int, data: Data)? {
    // type(u32 BE) mimeLen(u32 BE) mime descLen(u32 BE) desc w h depth colors dataLen(u32 BE) data
    guard body.count >= 4 else { return nil }
    func be32(_ at: Int) -> Int {
      guard at + 4 <= body.count else { return 0 }
      return Int(body[at]) << 24 | Int(body[at + 1]) << 16 | Int(body[at + 2]) << 8 | Int(body[at + 3])
    }
    let pictureType = be32(0)
    let mimeLen = be32(4)
    var offset = 8 + mimeLen
    guard offset + 4 <= body.count else { return nil }
    let descLen = be32(offset)
    offset += 4 + descLen
    guard offset + 16 + 4 <= body.count else { return nil }
    offset += 16 // width / height / depth / colors
    let dataLen = be32(offset)
    offset += 4
    guard dataLen > 0, offset + dataLen <= body.count else { return nil }
    return (pictureType, Data(body[offset..<(offset + dataLen)]))
  }
}
