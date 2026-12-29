import AlarmKit
import Foundation

/// Metadata serialized with an AlarmKit activity. Add this source file to both
/// the host app and its Widget Extension targets when integrating the widget.
@available(iOS 26.0, *)
public struct SystemAlarmMetadata: AlarmMetadata, Codable, Hashable, Sendable {
  public let logicalID: String
  public let fireAtEpochMillis: Int64
  public let title: String
  public let body: String?

  public init(
    logicalID: String,
    fireAtEpochMillis: Int64,
    title: String,
    body: String?
  ) {
    self.logicalID = logicalID
    self.fireAtEpochMillis = fireAtEpochMillis
    self.title = title
    self.body = body
  }
}
