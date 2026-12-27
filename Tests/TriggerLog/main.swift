import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    guard condition() else { fatalError(message) }
}

let sampleSettings = TriggerLogSettings(
    lockRSSI: -80,
    unlockRSSI: -60,
    lockDelay: 5,
    signalTimeout: 60,
    lockOnSignalLoss: true,
    lockLogic: 0,
    unlockLogic: 0
)

func makeEntry(at timestamp: TimeInterval,
               action: TriggerLogAction = .unlock,
               reason: TriggerLogReason = .close,
               device: String = "iPhone",
               rssi: Int? = -64,
               event: TriggerLogEvent? = nil,
               result: TriggerLogResult = .unknown,
               retryCount: Int? = nil,
               delaySeconds: Int? = nil,
               timeoutSeconds: Int? = nil,
               lockOutcome: TriggerLogLockOutcome? = nil,
               settings: TriggerLogSettings? = sampleSettings) -> TriggerLogEntry {
    TriggerLogEntry(timestamp: timestamp,
                    action: action,
                    reason: reason,
                    method: action == .unlock ? .password : .none,
                    logic: 0,
                    deviceName: device,
                    deviceIdentifier: "aa-bb-cc-dd-ee-ff",
                    rssi: rssi,
                    event: event,
                    result: result,
                    retryCount: retryCount,
                    delaySeconds: delaySeconds,
                    timeoutSeconds: timeoutSeconds,
                    lockOutcome: lockOutcome,
                    settings: settings)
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
check(legacyStore.entries[0].event == .unlock && legacyStore.entries[0].result == .unknown,
      "Older lock/unlock entries must load as unlock events with an unknown result")

store.setRetention(.days15, now: now)
store.append(makeEntry(at: now - 20, action: .lock, reason: .away, device: "away-lock",
                       result: .success, delaySeconds: 5, lockOutcome: .sleepDisplay), now: now)
store.append(makeEntry(at: now - 19, action: .lock, reason: .lost, device: "lost-lock",
                       rssi: nil, result: .success, timeoutSeconds: 60), now: now)
store.append(makeEntry(at: now - 18, action: .unlock, reason: .close, device: "unlock-fail",
                       result: .failure, retryCount: 2), now: now)
store.append(makeEntry(at: now - 17, action: .unlock, reason: .watchExhausted, device: "watch",
                       rssi: -64, event: .unlock, result: .failure, retryCount: 3), now: now)
store.append(makeEntry(at: now - 16, action: .unlock, reason: .close, device: "wake-only",
                       event: .wakeWithoutUnlocking, result: .success), now: now)
store.append(makeEntry(at: now - 15, action: .lock, reason: .close, device: "wake-display",
                       event: .proximityWake, result: .failure), now: now)
store.append(makeEntry(at: now - 14, action: .lock, reason: .none, device: "",
                       rssi: nil, event: .displaySleep, result: .success, settings: sampleSettings), now: now)
store.append(makeEntry(at: now - 13, action: .unlock, reason: .none, device: "",
                       rssi: nil, event: .userUnlock, result: .success), now: now)
store.append(makeEntry(at: now - 12, action: .lock, reason: .away, device: "busy",
                       event: .preventLock, result: .success), now: now)
store.append(makeEntry(at: now - 11, action: .lock, reason: .none, device: "",
                       rssi: nil, event: .bluetoothOff, result: .success), now: now)
store.append(makeEntry(at: now - 10, action: .lock, reason: .none, device: "iPhone",
                       rssi: -55, event: .monitorChecked, result: .success), now: now)
store.append(makeEntry(at: now - 9, action: .unlock, reason: .passwordNotSet, device: "iPhone",
                       event: .unlockFailure, result: .failure), now: now)
store.append(makeEntry(at: now - 8, action: .lock, reason: .manual, device: "Manual",
                       rssi: nil, result: .success, lockOutcome: .screensaver), now: now)
store.append(makeEntry(at: now - 7, action: .lock, reason: .none, device: "",
                       rssi: nil, event: .screensaverStart, result: .success), now: now)
store.append(makeEntry(at: now - 6, action: .lock, reason: .screensaver, device: "iPhone",
                       event: .screensaverEscape, result: .success), now: now)
store.append(makeEntry(at: now - 5, action: .lock, reason: .none, device: "",
                       rssi: nil, event: .screensaverStop, result: .success), now: now)
store.append(makeEntry(at: now - 4, action: .lock, reason: .none, device: "",
                       rssi: nil, event: .systemSleep, result: .success), now: now)
store.append(makeEntry(at: now - 3, action: .lock, reason: .none, device: "",
                       rssi: nil, event: .systemWake, result: .success), now: now)
store.append(makeEntry(at: now - 2, action: .lock, reason: .none, device: "iPhone",
                       event: .monitorUnchecked, result: .success), now: now)
store.append(makeEntry(at: now - 1, action: .unlock, reason: .accessibilityMissing, device: "iPhone",
                       event: .unlockFailure, result: .failure), now: now)
store.append(makeEntry(at: now, action: .unlock, reason: .permissionRecovered, device: "",
                       rssi: nil, event: .unlockFailure, result: .success), now: now)

let expanded = TriggerLogStore(fileURL: fileURL, defaults: defaults)
check(expanded.entries.contains(where: { $0.reason == .away && $0.delaySeconds == 5 && $0.lockOutcome == .sleepDisplay && $0.result == .success }),
      "Away-lock entries must persist delay, success, and sleep-display outcome")
check(expanded.entries.contains(where: { $0.reason == .lost && $0.timeoutSeconds == 60 && $0.rssi == nil }),
      "Lost-lock entries must persist timeout duration and a missing RSSI")
check(expanded.entries.contains(where: { $0.deviceName == "unlock-fail" && $0.result == .failure && $0.retryCount == 2 }),
      "Failed password unlocks must persist the retry count")
check(expanded.entries.contains(where: { $0.reason == .watchExhausted && $0.retryCount == 3 && $0.result == .failure }),
      "Exhausted Apple Watch unlock attempts must persist while still locked")
check(expanded.entries.contains(where: { $0.event == .wakeWithoutUnlocking && $0.result == .success }),
      "Wake-without-unlocking events must persist")
check(expanded.entries.contains(where: { $0.event == .proximityWake && $0.result == .failure }),
      "Proximity display wake must persist whether the display woke")
check(expanded.entries.contains(where: { $0.event == .userUnlock }),
      "User or system unlock must persist separately from BLEUnlock unlock")
check(expanded.entries.contains(where: { $0.event == .preventLock && $0.reason == .away }),
      "Prevent-lock-while-active events must persist")
check(expanded.entries.contains(where: { $0.event == .bluetoothOff }),
      "Bluetooth powered-off events must persist")
check(expanded.entries.contains(where: { $0.event == .monitorChecked && $0.rssi == -55 }),
      "Monitor-device selection must persist with RSSI when available")
check(expanded.entries.contains(where: { $0.event == .unlockFailure && $0.reason == .passwordNotSet }),
      "Unlock failures must persist the password-not-set reason")
check(expanded.entries.contains(where: { $0.reason == .manual && $0.lockOutcome == .screensaver && $0.settings == sampleSettings }),
      "Lock entries must persist screensaver-as-lock outcome and the settings in effect")
check(expanded.entries.contains(where: { $0.settings?.lockRSSI == -80 && $0.settings?.unlockLogic == 0 }),
      "Settings snapshots must persist lock RSSI, unlock RSSI, delay, timeout, and any/all logic")
check(expanded.entries.contains(where: { $0.event == .screensaverStart })
      && expanded.entries.contains(where: { $0.event == .screensaverEscape })
      && expanded.entries.contains(where: { $0.event == .screensaverStop }),
      "Screensaver start, Escape, and stop must persist as their own events")
check(expanded.entries.contains(where: { $0.event == .systemSleep })
      && expanded.entries.contains(where: { $0.event == .systemWake }),
      "System sleep and system wake must persist")
check(expanded.entries.contains(where: { $0.event == .monitorUnchecked }),
      "Unchecking a monitored device must persist")
check(expanded.entries.contains(where: { $0.event == .unlockFailure && $0.reason == .accessibilityMissing && $0.result == .failure }),
      "A missing accessibility permission must persist as a failed unlock")
check(expanded.entries.contains(where: { $0.event == .unlockFailure && $0.reason == .permissionRecovered && $0.result == .success }),
      "An unlock retry after permission recovery must persist")

let updated = expanded.updateLast(where: { $0.reason == .manual && $0.event == .lock }) { entry in
    entry.lockOutcome = .screensaverAndSleepDisplay
}
check(updated, "The latest matching lock entry must be updatable")
let afterOutcomeUpdate = TriggerLogStore(fileURL: fileURL, defaults: defaults)
check(afterOutcomeUpdate.entries.contains(where: { $0.reason == .manual && $0.lockOutcome == .screensaverAndSleepDisplay }),
      "Lock outcomes attached after the lock entry is written must persist")

defaults.set(123, forKey: TriggerLogRetention.defaultsKey)
let fallback = TriggerLogStore(fileURL: tempRoot.appendingPathComponent("missing.json"), defaults: defaults)
check(fallback.retention == .day1, "Unknown retention values must fall back to 1 day")

check(TriggerLogRetention.allCases.map(\.rawValue) == [21600, 43200, 86400, 604800, 1296000],
      "Retention options must be 6 hours, 12 hours, 1 day, 7 days, and 15 days")

defaults.removePersistentDomain(forName: suiteName)
print("Passed \(checks) trigger-log checks")
