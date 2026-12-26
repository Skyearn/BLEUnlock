import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    guard condition() else { fatalError(message) }
}

func makeEntry(at timestamp: TimeInterval,
               action: TriggerLogAction = .unlock,
               reason: TriggerLogReason = .close,
               device: String = "iPhone",
               rssi: Int? = -64) -> TriggerLogEntry {
    TriggerLogEntry(timestamp: timestamp,
                    action: action,
                    reason: reason,
                    method: action == .unlock ? .password : .none,
                    logic: 0,
                    deviceName: device,
                    deviceIdentifier: "aa-bb-cc-dd-ee-ff",
                    rssi: rssi)
}

let tempRoot = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    .appendingPathComponent("bleunlock-trigger-log-tests-\(UUID().uuidString)", isDirectory: true)
try! FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempRoot) }

let suiteName = "bleunlock.trigger-log.tests.\(UUID().uuidString)"
guard let defaults = UserDefaults(suiteName: suiteName) else {
    fatalError("Unable to create isolated UserDefaults suite")
}
defaults.removePersistentDomain(forName: suiteName)

let fileURL = tempRoot.appendingPathComponent("trigger-log.json")
let store = TriggerLogStore(fileURL: fileURL, defaults: defaults)

check(store.retention == .day1, "Default retention must be 1 day")
check(store.entries.isEmpty, "A missing log file must start empty")

let now = Date().timeIntervalSince1970
store.append(makeEntry(at: now - 90_000, action: .lock, reason: .away, device: "old"), now: now)
store.append(makeEntry(at: now - 3_600, device: "recent", rssi: -61), now: now)
check(store.entries.map(\.deviceName) == ["recent"], "Default 1-day retention must drop entries older than 24 hours")
let persistedAfterAppend = TriggerLogStore(fileURL: fileURL, defaults: defaults)
check(persistedAfterAppend.entries.map(\.deviceName) == ["recent"],
      "Appending a current entry must persist even when pruning removes nothing")

store.setRetention(.hours6, now: now)
check(store.retention == .hours6, "Retention must update immediately")
check(defaults.integer(forKey: TriggerLogRetention.defaultsKey) == TriggerLogRetention.hours6.rawValue,
      "Retention must persist in UserDefaults")
store.append(makeEntry(at: now - 7_200, action: .lock, reason: .lost, device: "two-hours"), now: now)
check(store.entries.map(\.deviceName) == ["recent", "two-hours"], "6-hour retention must keep entries newer than 6 hours")

store.append(makeEntry(at: now - 22_000, device: "stale"), now: now)
check(!store.entries.contains(where: { $0.deviceName == "stale" }), "Appending must prune entries outside the current retention window")

store.setRetention(.days15, now: now)
store.append(makeEntry(at: now - 90_000, action: .lock, reason: .manual, device: "kept-for-15-days"), now: now)
check(store.entries.contains(where: { $0.deviceName == "kept-for-15-days" }), "15-day retention must keep a 25-hour-old entry")
store.setRetention(.hours12, now: now)
check(!store.entries.contains(where: { $0.deviceName == "kept-for-15-days" }), "Shortening retention must prune immediately")

let reloaded = TriggerLogStore(fileURL: fileURL, defaults: defaults)
check(reloaded.retention == .hours12, "Retention must survive process restart")
check(reloaded.entries.map(\.deviceName) == store.entries.map(\.deviceName), "Log entries must survive process restart")
check(reloaded.entries.contains(where: { $0.action == .lock && $0.reason == .lost }),
      "Lock entries must persist with their trigger condition")
check(reloaded.entries.contains(where: { $0.deviceName == "recent" && $0.rssi == -61 }),
      "Trigger RSSI must persist with the log entry")

store.append(makeEntry(at: now - 60, action: .lock, reason: .manual, device: "Manual", rssi: nil), now: now)
check(store.entries.contains(where: { $0.deviceName == "Manual" && $0.rssi == nil }),
      "A trigger without RSSI must store a missing reading rather than inventing a value")
check(TriggerLogEntry.normalizedRSSI(0) == nil && TriggerLogEntry.normalizedRSSI(12) == nil,
      "Invalid RSSI values must be treated as missing")

let legacyURL = tempRoot.appendingPathComponent("legacy-trigger-log.json")
let legacyJSON = """
[{"timestamp":\(now - 30),"action":"unlock","reason":"close","method":"password","logic":0,"deviceName":"legacy","deviceIdentifier":"aa"}]
"""
try! legacyJSON.data(using: .utf8)!.write(to: legacyURL)
let legacyStore = TriggerLogStore(fileURL: legacyURL, defaults: defaults)
check(legacyStore.entries.count == 1 && legacyStore.entries[0].rssi == nil,
      "Older log files without RSSI must still load")

defaults.set(123, forKey: TriggerLogRetention.defaultsKey)
let fallback = TriggerLogStore(fileURL: tempRoot.appendingPathComponent("missing.json"), defaults: defaults)
check(fallback.retention == .day1, "Unknown retention values must fall back to 1 day")

check(TriggerLogRetention.allCases.map(\.rawValue) == [21600, 43200, 86400, 604800, 1296000],
      "Retention options must be 6 hours, 12 hours, 1 day, 7 days, and 15 days")

defaults.removePersistentDomain(forName: suiteName)
print("Passed \(checks) trigger-log checks")
