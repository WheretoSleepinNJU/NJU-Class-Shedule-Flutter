import Foundation

struct AlarmRebuildRecord {
  let id: String
  let fireAtEpochMillis: Int64
  let title: String
  let body: String?
  let soundAsset: String?
  let snoozeMillis: Int64?
  let payload: [String: Any]
  let platformId: String?

  var map: [String: Any] {
    [
      "id": id,
      "fireAtEpochMillis": fireAtEpochMillis,
      "title": title,
      "body": body as Any? ?? NSNull(),
      "soundAsset": soundAsset as Any? ?? NSNull(),
      "snoozeMillis": snoozeMillis as Any? ?? NSNull(),
      "payload": payload,
      "platformId": platformId as Any? ?? NSNull()
    ]
  }

  init(request: AlarmRequestValue, platformId: String?) {
    id = request.id
    fireAtEpochMillis = Int64(request.fireAt.timeIntervalSince1970 * 1000)
    title = request.title
    body = request.body
    soundAsset = request.soundAsset
    snoozeMillis = request.snoozeMillis
    payload = request.payload
    self.platformId = platformId
  }

  init?(map: [String: Any]) {
    guard let id = map["id"] as? String,
          let fireAt = (map["fireAtEpochMillis"] as? NSNumber)?.int64Value,
          let title = map["title"] as? String else {
      return nil
    }
    self.id = id
    fireAtEpochMillis = fireAt
    self.title = title
    body = map["body"] as? String
    soundAsset = map["soundAsset"] as? String
    snoozeMillis = (map["snoozeMillis"] as? NSNumber)?.int64Value
    payload = map["payload"] as? [String: Any] ?? [:]
    platformId = map["platformId"] as? String
  }

  var fireAt: Date {
    Date(timeIntervalSince1970: Double(fireAtEpochMillis) / 1000)
  }
}

/// This deliberately uses the app's own Application Support container. It does
/// not require an App Group entitlement, and App Intents can append events when
/// no Flutter engine is alive.
enum AlarmPersistence {
  private static let lock = NSRecursiveLock()
  private static let filename = "system-alarm-journal.json"

  static func record(for id: String) -> AlarmRebuildRecord? {
    lock.lock()
    defer { lock.unlock() }
    let values = readRoot()["records"] as? [String: [String: Any]] ?? [:]
    guard let value = values[id] else { return nil }
    return AlarmRebuildRecord(map: value)
  }

  static func records() -> [AlarmRebuildRecord] {
    lock.lock()
    defer { lock.unlock() }
    let values = readRoot()["records"] as? [String: [String: Any]] ?? [:]
    return values.values.compactMap(AlarmRebuildRecord.init(map:))
  }

  static func put(_ record: AlarmRebuildRecord) throws {
    lock.lock()
    defer { lock.unlock() }
    var root = readRoot()
    var records = root["records"] as? [String: [String: Any]] ?? [:]
    records[record.id] = record.map
    root["records"] = records
    try writeRoot(root)
  }

  static func removeRecord(id: String) throws {
    lock.lock()
    defer { lock.unlock() }
    var root = readRoot()
    var records = root["records"] as? [String: [String: Any]] ?? [:]
    records.removeValue(forKey: id)
    root["records"] = records
    try writeRoot(root)
  }

  static func appendIntentEvent(id: String, kind: String) throws {
    lock.lock()
    defer { lock.unlock() }

    var root = readRoot()
    let record = (root["records"] as? [String: [String: Any]])?[id]
    let fireAt = (record?["fireAtEpochMillis"] as? NSNumber)?.int64Value ?? 0
    let uniqueKey = "\(id)|\(kind)|\(fireAt)"
    var journal = root["journal"] as? [[String: Any]] ?? []
    guard !journal.contains(where: { $0["_key"] as? String == uniqueKey }) else { return }

    let event: [String: Any] = [
      "_key": uniqueKey,
      "id": id,
      "kind": kind,
      "reliability": "bestEffort",
      "atEpochMillis": Int64(Date().timeIntervalSince1970 * 1000),
      "payload": record?["payload"] as? [String: Any] ?? [:],
      "message": NSNull()
    ]
    journal.append(event)
    root["journal"] = journal
    try writeRoot(root)
    var publicEvent = event
    publicEvent.removeValue(forKey: "_key")
    AlarmEventBroadcast.emit(publicEvent)
  }

  static func pendingJournalEvents() -> [[String: Any]] {
    lock.lock()
    defer { lock.unlock() }
    let journal = readRoot()["journal"] as? [[String: Any]] ?? []
    return journal.map { item in
      var event = item
      event.removeValue(forKey: "_key")
      return event
    }
  }

  private static func readRoot() -> [String: Any] {
    guard let url = fileURL, let data = try? Data(contentsOf: url) else {
      return ["records": [String: [String: Any]](), "journal": [[String: Any]]()]
    }
    do {
      return try JSONSerialization.jsonObject(with: data) as? [String: Any]
        ?? ["records": [String: [String: Any]](), "journal": [[String: Any]]()]
    } catch {
      return ["records": [String: [String: Any]](), "journal": [[String: Any]]()]
    }
  }

  private static func writeRoot(_ root: [String: Any]) throws {
    guard JSONSerialization.isValidJSONObject(root) else {
      throw NSError(
        domain: "system_alarm.persistence",
        code: 1,
        userInfo: [NSLocalizedDescriptionKey: "Alarm data is not JSON-serializable."]
      )
    }
    guard let url = fileURL else {
      throw NSError(
        domain: "system_alarm.persistence",
        code: 2,
        userInfo: [NSLocalizedDescriptionKey: "Application Support directory is unavailable."]
      )
    }
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    try data.write(to: url, options: .atomic)
  }

  private static var fileURL: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("system_alarm", isDirectory: true)
      .appendingPathComponent(filename, isDirectory: false)
  }
}
