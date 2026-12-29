import CryptoKit
import Foundation

enum StableAlarmUUID {
  // RFC 4122 DNS namespace, used as the fixed namespace for logical alarm IDs.
  private static let namespace = UUID(uuidString: "6ba7b810-9dad-11d1-80b4-00c04fd430c8")!

  static func make(for logicalID: String) -> UUID {
    var namespace = Self.namespace.uuid
    let namespaceData = withUnsafeBytes(of: &namespace) { Data($0) }
    let digest = Insecure.SHA1.hash(data: namespaceData + Data(logicalID.utf8))
    var bytes = Array(digest.prefix(16))
    bytes[6] = (bytes[6] & 0x0f) | 0x50
    bytes[8] = (bytes[8] & 0x3f) | 0x80
    return UUID(uuid: (
      bytes[0], bytes[1], bytes[2], bytes[3],
      bytes[4], bytes[5], bytes[6], bytes[7],
      bytes[8], bytes[9], bytes[10], bytes[11],
      bytes[12], bytes[13], bytes[14], bytes[15]
    ))
  }
}
