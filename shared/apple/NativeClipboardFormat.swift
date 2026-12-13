import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import FlutterMacOS
#else
import Flutter
#endif

enum NativeClipboardFormat {
  static let maxCount = 64
  static let maxBytes = 64 * 1024 * 1024
  // A native string has a defined encoding. The other reversible MIME mappings
  // come from the OS registry, including types installed by third-party apps.
  private static let utf8 = "text/plain;charset=utf-8"

  struct Representation {
    let identifier: String
    let name: String
    let position: Int

    var isTIFF: Bool { identifier == UTType.tiff.identifier }

    func payload(_ data: Data) -> (name: String, bytes: Data) {
      if isTIFF, let png = smallerPNG(data) { return ("image/png", png) }
      return (name, data)
    }

    private func smallerPNG(_ data: Data) -> Data? {
      // Do not flatten multi-page, rotated, high-depth or already compressed TIFFs.
      guard data.count <= maxBytes,
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetType(source) as String? == identifier,
            CGImageSourceGetCount(source) == 1,
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let tiff = info[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
            tiff[kCGImagePropertyTIFFCompression] as? Int == 1,
            (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1,
            info[kCGImagePropertyDepth] as? Int == 8,
            let model = info[kCGImagePropertyColorModel] as? String, model == "RGB" || model == "Gray",
            let width = info[kCGImagePropertyPixelWidth] as? Int, width > 0,
            let height = info[kCGImagePropertyPixelHeight] as? Int, height > 0,
            width <= maxBytes / 4 / height else { return nil }
      let png = NSMutableData()
      guard let dest = CGImageDestinationCreateWithData(png as CFMutableData, UTType.png.identifier as CFString, 1, nil)
      else { return nil }
      CGImageDestinationAddImageFromSource(dest, source, 0, nil)
      guard CGImageDestinationFinalize(dest), png.length < data.count else { return nil }
      return png as Data
    }
  }

  // Read each type once. Reserve space for text and other native formats before
  // considering alternate images, but keep the original order on the wire.
  final class Snapshot {
    let types: [Representation]
    private(set) var remaining: Int
    private var values: [String: FlutterStandardTypedData] = [:]
    private var order: [(Int, String)] = []
    private var imageName: String?
    private var hasImage: Bool { imageName != nil }
    private var imageTooLarge = false

    private static let images = [UTType.gif, .png, .jpeg, .heic, .webP, .tiff].map(\.identifier)

    init(_ identifiers: [String], limit: Int) {
      remaining = limit
      var seen = Set<String>()
      var required: [Representation] = []
      var images: [String: Representation] = [:]
      var pdf: Representation?
      for (index, id) in identifiers.enumerated() {
        guard let name = NativeClipboardFormat.name(for: id), seen.insert(name).inserted else { continue }
        let type = Representation(identifier: id, name: name, position: index)
        if Self.images.contains(id) { images[id] = type }
        else if id == UTType.pdf.identifier { pdf = type }
        else { required.append(type) }
      }
      types = required + Self.images.compactMap { images[$0] } + [pdf].compactMap { $0 }
    }

    // A single item can advertise multiple encodings of the same image.
    func shouldRead(_ type: Representation) -> Bool {
      type.isTIFF || !hasImage || !Self.images.contains(type.identifier)
    }

    func canSkipTIFF(at url: URL) -> Bool {
      guard hasImage, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
      return CGImageSourceGetCount(source) == 1
    }

    func append(_ type: Representation, _ data: Data?) -> Bool {
      if type.isTIFF, let preview = imageName {
        // A PNG may be only the first page. Inspect the TIFF without re-encoding it.
        guard let data else { return false }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 1 else { return true }
        remaining += values.removeValue(forKey: preview)?.data.count ?? 0
        order.removeAll { $0.1 == preview }
        imageName = nil
      }
      let image = Self.images.contains(type.identifier)
      guard let payload = data.map(type.payload), payload.bytes.count <= remaining, order.count < maxCount else {
        if type.identifier == UTType.pdf.identifier { return hasImage }
        if !image || type.identifier == UTType.gif.identifier { return false }
        imageTooLarge = true
        return true
      }
      guard !payload.bytes.isEmpty, canPublish(payload.bytes, as: type.identifier) else { return true }
      if image { imageName = payload.name }
      remaining -= payload.bytes.count
      values[payload.name] = FlutterStandardTypedData(bytes: payload.bytes)
      order.append((type.position, payload.name))
      return true
    }

    func result(revision: Int) -> [String: Any]? {
      if imageTooLarge && !hasImage { return ["revision": revision, "tooLarge": true] }
      guard !values.isEmpty else { return nil }
      return ["revision": revision, "formats": values, "formatOrder": order.sorted { $0.0 < $1.0 }.map(\.1)]
    }
  }

  static func isFile(_ identifier: String) -> Bool {
    let lower = identifier.lowercased()
    if lower.hasPrefix("com.apple.documentmanager.") || lower.hasPrefix("com.apple.fileprovider.") ||
        lower == "com.apple.pasteboard.promised-file-url" || lower == "com.apple.nsurl.file-url" {
      return true
    }
    guard let type = UTType(identifier) else { return false }
    return type.conforms(to: .fileURL) || type.conforms(to: .directory) ||
      type.conforms(to: .resolvable) || type.conforms(to: .urlBookmarkData) ||
      type.conforms(to: .bookmark)
  }

  private static func allowsIdentifier(_ identifier: String) -> Bool {
    guard identifier.contains("."),
          !identifier.split(separator: ".", omittingEmptySubsequences: false).contains(where: \.isEmpty),
          identifier.utf8.allSatisfy({ byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) ||
              byte == 45 || byte == 46 || byte >= 128
          }), !isFile(identifier) else { return false }
    let lower = identifier.lowercased()
    return !lower.hasPrefix("org.nspasteboard.") && !lower.hasPrefix("com.apple.pasteboard.") &&
      !lower.hasPrefix("com.apple.appkit.pasteboard.") && !lower.hasPrefix("com.apple.finder.") &&
      !lower.hasPrefix("com.osmium.clipboard.") && !lower.hasPrefix("org.osmium.clipboard.")
  }

  static func name(for identifier: String) -> String? {
    guard allowsIdentifier(identifier) else { return nil }
    if identifier == UTType.utf8PlainText.identifier { return utf8 }
    if identifier == UTType.rtf.identifier { return "text/rtf" }
    if let type = UTType(identifier), let mime = type.preferredMIMEType, mime.utf8.count <= 255,
       UTType(mimeType: mime)?.identifier == identifier {
      return mime
    }
    let wire = "apple:" + identifier
    return wire.utf8.count <= 255 ? wire : nil
  }

  private static func identifier(for name: String) -> String? {
    guard name.utf8.count <= 255 else { return nil }
    if name == utf8 { return UTType.utf8PlainText.identifier }
    if name == "text/rtf" || name == "application/rtf" { return UTType.rtf.identifier }
    if name.hasPrefix("apple:") {
      let identifier = String(name.dropFirst("apple:".count))
      return allowsIdentifier(identifier) ? identifier : nil
    }
    guard let slash = name.firstIndex(of: "/"), !name[..<slash].contains(":"),
          let type = UTType(mimeType: name), allowsIdentifier(type.identifier) else { return nil }
    return type.identifier
  }

  static func canPublish(_ data: Data, as identifier: String) -> Bool {
    // Generic URL types can carry file URLs even when a file-specific type is absent.
    guard UTType(identifier)?.conforms(to: .url) == true else { return true }
    guard let raw = String(data: data, encoding: .utf8), let url = URL(string: raw),
          let scheme = url.scheme else { return false }
    return scheme.lowercased() != "file" && !url.isFileURL
  }

  static func writableRepresentations(
    _ raw: Any?, limit: Int = NativeClipboardFormat.maxBytes
  ) -> [String: Data]? {
    guard let formats = raw as? [String: FlutterStandardTypedData],
          !formats.isEmpty, formats.count <= maxCount else { return nil }
    var native: [String: Data] = [:]
    var remaining = limit
    for (format, value) in formats {
      guard let identifier = identifier(for: format), native[identifier] == nil,
            canPublish(value.data, as: identifier) else { continue }
      guard value.data.count <= remaining else { return nil }
      native[identifier] = value.data
      remaining -= value.data.count
    }
    return native.isEmpty ? nil : native
  }
}
