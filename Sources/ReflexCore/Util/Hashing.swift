import Foundation

/// FNV-1a 64-bit, hex. Enough to recognise identical states in the log; not a security hash.
public func stableHash(_ text: String) -> String {
  var hash: UInt64 = 0xcbf2_9ce4_8422_2325
  for byte in text.utf8 {
    hash ^= UInt64(byte)
    hash &*= 0x0000_0100_0000_01b3
  }
  return String(hash, radix: 16, uppercase: false)
}
