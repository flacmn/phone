import AVFoundation
import Flutter

/// Tags and stream details of files that aren't FLAC (MP3, AAC, ALAC, WAV, AIFF), through AVFoundation, in the shape
/// the app's Dart FLAC reader gives (lib/library/flac.dart). FLAC itself is read in Dart.
enum Meta {
  static func read(path: String, _ result: @escaping FlutterResult) {
    let url = URL(fileURLWithPath: path)
    Task {
      var m: [String: Any] = [:]
      if let f = try? AVAudioFile(forReading: url) {
        let d = f.fileFormat.streamDescription.pointee
        let sr = f.fileFormat.sampleRate
        let dur = sr > 0 ? Double(f.length) / sr : 0
        m["sr"] = Int(sr)
        m["dur"] = dur
        m["bps"] = bitDepth(d)
        m["codec"] = d.mFormatID == kAudioFormatAppleLossless ? "alac" : ""
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs?[.size] as? NSNumber)?.doubleValue ?? 0
        if dur > 0 { m["kbps"] = size * 8 / dur / 1000 }
      }
      m["tags"] = await tags(url)
      let out = m
      DispatchQueue.main.async { result(out) }
    }
  }

  /// The cover embedded in an MP3 or M4A file, or nil.
  static func artwork(path: String, _ result: @escaping FlutterResult) {
    Task {
      var bytes: Data?
      let asset = AVURLAsset(url: URL(fileURLWithPath: path))
      if let items = try? await asset.load(.commonMetadata) {
        for item in items where item.commonKey == .commonKeyArtwork {
          if let d = try? await item.load(.dataValue) {
            bytes = d
            break
          }
        }
      }
      let out = bytes.map { FlutterStandardTypedData(bytes: $0) }
      DispatchQueue.main.async { result(out) }
    }
  }

  /// PCM files say their bit depth outright; ALAC says it in its format flags; lossy formats have none.
  private static func bitDepth(_ d: AudioStreamBasicDescription) -> Int {
    if d.mBitsPerChannel > 0 { return Int(d.mBitsPerChannel) }
    guard d.mFormatID == kAudioFormatAppleLossless else { return 0 }
    switch d.mFormatFlags {
    case 1: return 16
    case 2: return 20
    case 3: return 24
    case 4: return 32
    default: return 0
    }
  }

  private static func tags(_ url: URL) async -> [String: String] {
    var out: [String: String] = [:]
    guard let items = try? await AVURLAsset(url: url).load(.metadata) else { return out }
    for item in items {
      // GENRE keeps every value, a line apart, as the Dart FLAC reader does; other tags their first
      guard let key = name(item), out[key] == nil || key == "GENRE" else { continue }
      if item.identifier == .iTunesMetadataPredefinedGenre, let data = try? await item.load(.dataValue) {
        let b = [UInt8](data)                 // iTunes: ID3v1's genre number plus one, in two bytes
        let n = b.count >= 2 ? (Int(b[0]) << 8) | Int(b[1]) : 0
        if n > 0 { add(&out, key, "(\(n - 1))") }
      } else if key == "COMPILATION", let n = try? await item.load(.numberValue) {
        if n.intValue != 0 { out[key] = "1" }
      } else if let v = try? await item.load(.stringValue), !v.trimmingCharacters(in: .whitespaces).isEmpty {
        add(&out, key, v.trimmingCharacters(in: .whitespaces))
      } else if key == "TRACKNUMBER" || key == "DISCNUMBER", let data = try? await item.load(.dataValue) {
        let b = [UInt8](data)                 // iTunes: 2 bytes of padding, then the number, then the total
        if b.count >= 4 { out[key] = String(Int(b[2]) << 8 | Int(b[3])) }
      }
    }
    return out
  }

  private static func add(_ out: inout [String: String], _ key: String, _ v: String) {
    if key == "GENRE", let had = out[key] { out[key] = had + "\n" + v } else { out[key] = v }
  }

  private static func name(_ item: AVMetadataItem) -> String? {
    switch item.identifier {
    case .commonIdentifierTitle?, .iTunesMetadataSongName?, .id3MetadataTitleDescription?: return "TITLE"
    case .commonIdentifierArtist?, .iTunesMetadataArtist?, .id3MetadataLeadPerformer?: return "ARTIST"
    case .iTunesMetadataAlbumArtist?, .id3MetadataBand?: return "ALBUMARTIST"
    case .commonIdentifierAlbumName?, .iTunesMetadataAlbum?, .id3MetadataAlbumTitle?: return "ALBUM"
    case .commonIdentifierCreationDate?, .iTunesMetadataReleaseDate?, .id3MetadataRecordingTime?, .id3MetadataYear?:
      return "DATE"
    case .iTunesMetadataTrackNumber?, .id3MetadataTrackNumber?: return "TRACKNUMBER"
    case .iTunesMetadataDiscNumber?, .id3MetadataPartOfASet?: return "DISCNUMBER"
    case .iTunesMetadataUserGenre?, .iTunesMetadataPredefinedGenre?, .id3MetadataContentType?: return "GENRE"
    case .iTunesMetadataDiscCompilation?: return "COMPILATION"
    default:
      // iTunes' compilation flag in an MP3 (TCMP), which AVFoundation names but has no constant for
      return item.identifier?.rawValue == "id3/TCMP" ? "COMPILATION" : nil
    }
  }
}
