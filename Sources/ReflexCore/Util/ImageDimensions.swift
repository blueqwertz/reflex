import Foundation

/// Reads pixel width and height from PNG and JPEG headers, without an image library (Linux).
public enum ImageDimensions {
  public static func of(_ data: Data) -> (width: Int, height: Int, format: ImageAsset.Format)? {
    let b = [UInt8](data.prefix(64 * 1024))
    if b.count >= 24, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 {
      return (be32(b, 16), be32(b, 20), .png)
    }
    guard b.count >= 4, b[0] == 0xFF, b[1] == 0xD8 else { return nil }
    var i = 2
    while i + 9 < b.count {
      guard b[i] == 0xFF else { i += 1; continue }
      let marker = b[i + 1]
      if marker == 0xD8 || marker == 0x01 || (0xD0...0xD7).contains(marker) { i += 2; continue }
      let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
      // SOF0…SOF15 except DHT (C4), JPG (C8), DAC (CC).
      if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
        let height = Int(b[i + 5]) << 8 | Int(b[i + 6])
        let width = Int(b[i + 7]) << 8 | Int(b[i + 8])
        return (width, height, .jpeg)
      }
      i += 2 + length
    }
    return nil
  }

  private static func be32(_ b: [UInt8], _ i: Int) -> Int {
    Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
  }
}
