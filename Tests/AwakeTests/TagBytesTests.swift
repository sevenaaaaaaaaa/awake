import XCTest

/// TagBytes 的字节级断言：手工拼 ID3v2 / FLAC 帧，验证歌词与前封面解析。
/// iOS 真机的 AVFoundation 对这些帧基本不给 identifier——这条链是「歌词全部
/// 没有识别出来」的主修复，规则变了这里先红。
final class TagBytesTests: XCTestCase {
  // MARK: - ID3v2.3

  private func id3v3(frames: [Data]) -> Data {
    var body = Data()
    for frame in frames {
      body.append(frame)
    }
    var header = Data("ID3".utf8)
    header.append(contentsOf: [0x03, 0x00, 0x00])
    header.append(syncsafe(body.count))
    return header + body
  }

  private func syncsafe(_ value: Int) -> [UInt8] {
    [
      UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F),
      UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F),
    ]
  }

  private func frame(id: String, body: Data) -> Data {
    var out = Data(id.utf8)
    let size = body.count
    out.append(contentsOf: [
      UInt8((size >> 24) & 0xFF), UInt8((size >> 16) & 0xFF),
      UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF),
    ])
    out.append(contentsOf: [0x00, 0x00])
    out.append(body)
    return out
  }

  /// USLT：enc=3(utf8) + lang + 空 descriptor + 正文。
  private func usltFrame(_ text: String) -> Data {
    var body = Data([0x03])
    body.append(contentsOf: [0x63, 0x68, 0x69]) // "chi" 任意语言码
    body.append(0x00) // descriptor 空终止
    body.append(contentsOf: text.utf8)
    return frame(id: "USLT", body: body)
  }

  /// APIC：enc=0 + "image/jpeg" + picType + 空 desc + 字节。
  private func apicFrame(type: UInt8, payload: Data) -> Data {
    var body = Data([0x00])
    body.append(contentsOf: Data("image/jpeg".utf8))
    body.append(0x00)
    body.append(type)
    body.append(0x00) // 空 description（latin1）
    body.append(payload)
    return frame(id: "APIC", body: body)
  }

  func testParsesUtf8Lyrics() throws {
    let lyrics = "月色太好 我也刚好"
    let tag = id3v3(frames: [usltFrame(lyrics)])
    let result = TagBytes.parse(tag)
    XCTAssertEqual(result.lyrics, lyrics)
  }

  func testFrontCoverBeatsOtherPictures() throws {
    let artist = Data(repeating: 0xAB, count: 32)
    let front = Data(repeating: 0xCD, count: 32)
    // 前封面先出现、艺人照后出现：仍然选 type 3。
    let tag = id3v3(frames: [apicFrame(type: 3, payload: front), apicFrame(type: 8, payload: artist)])
    let result = TagBytes.parse(tag)
    XCTAssertEqual(result.frontCover, front)
  }

  func testFallsBackToFirstPictureWhenNoFront() throws {
    let back = Data(repeating: 0x11, count: 24)
    let tag = id3v3(frames: [apicFrame(type: 4, payload: back)])
    let result = TagBytes.parse(tag)
    XCTAssertEqual(result.frontCover, back)
  }

  func testTagWithoutLyricsReturnsNil() {
    let tag = id3v3(frames: [apicFrame(type: 3, payload: Data(repeating: 0x01, count: 16))])
    let result = TagBytes.parse(tag)
    XCTAssertNil(result.lyrics)
  }

  // MARK: - FLAC

  private func vorbisCommentBlock(entries: [String], last: Bool = false) -> Data {
    var body = Data()
    let vendor = Data("Awake".utf8)
    body.append(contentsOf: withLittleEndian(Int32(vendor.count)))
    body.append(vendor)
    body.append(contentsOf: withLittleEndian(Int32(entries.count)))
    for entry in entries {
      body.append(contentsOf: withLittleEndian(Int32(entry.utf8.count)))
      body.append(contentsOf: entry.utf8)
    }
    var header = Data()
    let size = body.count
    header.append(contentsOf: [
      UInt8((last ? 0x80 : 0x00) | 4), UInt8((size >> 16) & 0xFF),
      UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF),
    ])
    return header + body
  }

  private func pictureBlock(type: UInt32, payload: Data) -> Data {
    var body = Data()
    body.append(contentsOf: withBigEndian(type))
    let mime = Data("image/jpeg".utf8)
    body.append(contentsOf: withBigEndian(UInt32(mime.count)))
    body.append(mime)
    body.append(contentsOf: withBigEndian(0)) // description
    body.append(contentsOf: withBigEndian(0)) // width
    body.append(contentsOf: withBigEndian(0)) // height
    body.append(contentsOf: withBigEndian(0)) // depth
    body.append(contentsOf: withBigEndian(0)) // colors
    body.append(contentsOf: withBigEndian(UInt32(payload.count)))
    body.append(payload)
    var header = Data()
    let size = body.count
    header.append(contentsOf: [
      UInt8(0x80 | 6), UInt8((size >> 16) & 0xFF), UInt8((size >> 8) & 0xFF), UInt8(size & 0xFF),
    ])
    return header + body
  }

  private func withLittleEndian(_ value: Int32) -> [UInt8] {
    withUnsafeBytes(of: value) { Array($0) }
  }

  private func withBigEndian(_ value: UInt32) -> [UInt8] {
    [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
  }

  func testFlacLyricsFromVorbisComment() {
    let data = Data("fLaC".utf8) + vorbisCommentBlock(entries: ["LYRICS=海面上的第一行"])
    let result = TagBytes.parse(data)
    XCTAssertEqual(result.lyrics, "海面上的第一行")
  }

  func testFlacPictureFrontCover() {
    let payload = Data(repeating: 0x7E, count: 40)
    let data = Data("fLaC".utf8) + pictureBlock(type: 3, payload: payload)
    let result = TagBytes.parse(data)
    XCTAssertEqual(result.frontCover, payload)
  }

  func testFlacParsesLyricsAndPictureTogether() {
    let payload = Data(repeating: 0x3C, count: 24)
    // VORBIS_COMMENT（type 4）在前、PICTURE（type 6）在后，最后块标志正确收尾。
    let data =
      Data("fLaC".utf8)
      + vorbisCommentBlock(entries: ["LYRICS=第二行", "TITLE=占位"])
      + pictureBlock(type: 6, payload: payload)
    let result = TagBytes.parse(data)
    XCTAssertEqual(result.lyrics, "第二行")
    XCTAssertEqual(result.frontCover, payload)
  }

  func testNonAudioBytesReturnEmpty() {
    let result = TagBytes.parse(Data("JUNKJUNK".utf8))
    XCTAssertNil(result.lyrics)
    XCTAssertNil(result.frontCover)
  }
}
