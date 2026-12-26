import Foundation

enum TriggerLogRetention: Int, CaseIterable {
    case hours6 = 21600
    case hours12 = 43200
    case day1 = 86400
    case days7 = 604800
    case days15 = 1296000

    static let `default` = TriggerLogRetention.day1
    static let defaultsKey = "triggerLogRetention"

    static func resolved(_ rawValue: Int) -> TriggerLogRetention {
        TriggerLogRetention(rawValue: rawValue) ?? .default
    }

    var duration: TimeInterval {
        TimeInterval(rawValue)
    }
}

enum TriggerLogAction: String, Codable {
    case lock
    case unlock
}

enum TriggerLogReason: String, Codable {
    case away
    case lost
    case manual
    case close
    case logic
    case wake
    case screensaver
}

enum TriggerLogMethod: String, Codable {
    case none
    case password
    case watch
}

struct TriggerLogEntry: Codable, Equatable {
    var timestamp: TimeInterval
    var action: TriggerLogAction
    var reason: TriggerLogReason
    var method: TriggerLogMethod
    var logic: Int
    var deviceName: String
    var deviceIdentifier: String
    var rssi: Int?

    init(timestamp: TimeInterval,
         action: TriggerLogAction,
         reason: TriggerLogReason,
         method: TriggerLogMethod,
         logic: Int,
         deviceName: String,
         deviceIdentifier: String,
         rssi: Int? = nil) {
        self.timestamp = timestamp
        self.action = action
        self.reason = reason
        self.method = method
        self.logic = logic
        self.deviceName = deviceName
        self.deviceIdentifier = deviceIdentifier
        self.rssi = TriggerLogEntry.normalizedRSSI(rssi)
    }

    static func normalizedRSSI(_ rssi: Int?) -> Int? {
        guard let rssi = rssi, rssi < 0 else { return nil }
        return rssi
    }
}

final class TriggerLogStore {
    private(set) var entries: [TriggerLogEntry] = []
    private(set) var retention: TriggerLogRetention
    private let fileURL: URL
    private let defaults: UserDefaults
    private let fileManager: FileManager

    init(fileURL: URL = TriggerLogStore.defaultFileURL(),
         defaults: UserDefaults = .standard,
         fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.defaults = defaults
        self.fileManager = fileManager
        if defaults.object(forKey: TriggerLogRetention.defaultsKey) != nil {
            retention = TriggerLogRetention.resolved(defaults.integer(forKey: TriggerLogRetention.defaultsKey))
        } else {
            retention = .default
        }
        load()
    }

    static func defaultFileURL(fileManager: FileManager = .default) -> URL {
        let base = (try? fileManager.url(for: .applicationSupportDirectory,
                                         in: .userDomainMask,
                                         appropriateFor: nil,
                                         create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        let directory = base.appendingPathComponent("BLEUnlock", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("trigger-log.json")
    }

    func load(now: TimeInterval = Date().timeIntervalSince1970) {
        guard fileManager.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([TriggerLogEntry].self, from: data) else {
            entries = []
            return
        }
        entries = decoded
        prune(now: now)
    }

    func append(_ entry: TriggerLogEntry, now: TimeInterval = Date().timeIntervalSince1970) {
        entries.append(entry)
        prune(now: now)
    }

    func setRetention(_ retention: TriggerLogRetention, now: TimeInterval = Date().timeIntervalSince1970) {
        self.retention = retention
        defaults.set(retention.rawValue, forKey: TriggerLogRetention.defaultsKey)
        prune(now: now)
    }

    @discardableResult
    func prune(now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        let cutoff = now - retention.duration
        let kept = entries.filter { $0.timestamp >= cutoff }
        let changed = kept.count != entries.count
        entries = kept
        save()
        return changed
    }

    private func save() {
        let directory = fileURL.deletingLastPathComponent()
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
