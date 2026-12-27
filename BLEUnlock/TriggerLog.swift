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

enum TriggerLogEvent: String, Codable {
    case lock
    case unlock
    case wakeWithoutUnlocking
    case proximityWake
    case displaySleep
    case systemSleep
    case systemWake
    case screensaverStart
    case screensaverStop
    case screensaverEscape
    case userUnlock
    case preventLock
    case bluetoothOff
    case monitorChecked
    case monitorUnchecked
    case unlockFailure

    static func resolved(event: TriggerLogEvent?, action: TriggerLogAction?) -> TriggerLogEvent {
        if let event = event {
            return event
        }
        switch action {
        case .unlock:
            return .unlock
        case .lock, .none:
            return .lock
        }
    }

    var legacyAction: TriggerLogAction {
        switch self {
        case .unlock, .wakeWithoutUnlocking, .userUnlock, .unlockFailure:
            return .unlock
        case .lock, .proximityWake, .displaySleep, .systemSleep, .systemWake,
             .screensaverStart, .screensaverStop, .screensaverEscape, .preventLock,
             .bluetoothOff, .monitorChecked, .monitorUnchecked:
            return .lock
        }
    }

    var recordsSignal: Bool {
        switch self {
        case .lock, .unlock, .wakeWithoutUnlocking, .proximityWake, .preventLock,
             .monitorChecked, .monitorUnchecked, .unlockFailure, .screensaverEscape:
            return true
        case .displaySleep, .systemSleep, .systemWake, .screensaverStart,
             .screensaverStop, .userUnlock, .bluetoothOff:
            return false
        }
    }
}

enum TriggerLogReason: String, Codable {
    case away
    case lost
    case manual
    case close
    case logic
    case wake
    case screensaver
    case none
    case passwordNotSet
    case accessibilityMissing
    case permissionRecovered
    case watchSent
    case watchRetry
    case watchExhausted
}

enum TriggerLogMethod: String, Codable {
    case none
    case password
    case watch
}

enum TriggerLogResult: String, Codable {
    case unknown
    case success
    case failure
}

enum TriggerLogLockOutcome: String, Codable {
    case lockScreen
    case screensaver
    case sleepDisplay
    case screensaverAndSleepDisplay
}

struct TriggerLogSettings: Codable, Equatable {
    var lockRSSI: Int
    var unlockRSSI: Int
    var lockDelay: Int
    var signalTimeout: Int
    var lockOnSignalLoss: Bool
    var lockLogic: Int
    var unlockLogic: Int
}

struct TriggerLogEntry: Codable, Equatable {
    var timestamp: TimeInterval
    var action: TriggerLogAction
    var event: TriggerLogEvent
    var reason: TriggerLogReason
    var method: TriggerLogMethod
    var logic: Int
    var deviceName: String
    var deviceIdentifier: String
    var rssi: Int?
    var result: TriggerLogResult
    var retryCount: Int?
    var delaySeconds: Int?
    var timeoutSeconds: Int?
    var lockOutcome: TriggerLogLockOutcome?
    var settings: TriggerLogSettings?

    init(timestamp: TimeInterval,
         action: TriggerLogAction,
         reason: TriggerLogReason,
         method: TriggerLogMethod,
         logic: Int,
         deviceName: String,
         deviceIdentifier: String,
         rssi: Int? = nil,
         event: TriggerLogEvent? = nil,
         result: TriggerLogResult = .unknown,
         retryCount: Int? = nil,
         delaySeconds: Int? = nil,
         timeoutSeconds: Int? = nil,
         lockOutcome: TriggerLogLockOutcome? = nil,
         settings: TriggerLogSettings? = nil) {
        self.timestamp = timestamp
        self.action = action
        self.event = event ?? TriggerLogEvent.resolved(event: nil, action: action)
        self.reason = reason
        self.method = method
        self.logic = logic
        self.deviceName = deviceName
        self.deviceIdentifier = deviceIdentifier
        self.rssi = TriggerLogEntry.normalizedRSSI(rssi)
        self.result = result
        self.retryCount = retryCount
        self.delaySeconds = delaySeconds
        self.timeoutSeconds = timeoutSeconds
        self.lockOutcome = lockOutcome
        self.settings = settings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
        action = try container.decodeIfPresent(TriggerLogAction.self, forKey: .action) ?? .lock
        event = TriggerLogEvent.resolved(
            event: try container.decodeIfPresent(TriggerLogEvent.self, forKey: .event),
            action: action
        )
        reason = try container.decodeIfPresent(TriggerLogReason.self, forKey: .reason) ?? .none
        method = try container.decodeIfPresent(TriggerLogMethod.self, forKey: .method) ?? .none
        logic = try container.decodeIfPresent(Int.self, forKey: .logic) ?? 0
        deviceName = try container.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        deviceIdentifier = try container.decodeIfPresent(String.self, forKey: .deviceIdentifier) ?? ""
        rssi = TriggerLogEntry.normalizedRSSI(try container.decodeIfPresent(Int.self, forKey: .rssi))
        result = try container.decodeIfPresent(TriggerLogResult.self, forKey: .result) ?? .unknown
        retryCount = try container.decodeIfPresent(Int.self, forKey: .retryCount)
        delaySeconds = try container.decodeIfPresent(Int.self, forKey: .delaySeconds)
        timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds)
        lockOutcome = try container.decodeIfPresent(TriggerLogLockOutcome.self, forKey: .lockOutcome)
        settings = try container.decodeIfPresent(TriggerLogSettings.self, forKey: .settings)
        if container.contains(.event) == false {
            action = event.legacyAction
        }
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

    @discardableResult
    func updateLast(where predicate: (TriggerLogEntry) -> Bool,
                    mutate: (inout TriggerLogEntry) -> Void) -> Bool {
        guard let index = entries.lastIndex(where: predicate) else { return false }
        mutate(&entries[index])
        save()
        return true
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
