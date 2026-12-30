import Foundation

var checks = 0
func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checks += 1
    guard condition() else { fatalError(message) }
}

let rawMAC = "AA:BB:CC:DD:EE:FF"
let rawUUID = "12345678-1234-1234-1234-123456789ABC"
let uuid1 = UUID(uuidString: rawUUID)!
let uuid2 = UUID(uuidString: "87654321-4321-4321-4321-CBA987654321")!

// Device references prefer a stable MAC hash, fall back to UUID, and never expose raw identifiers.
let macRef1 = DiagnosticDeviceRef.make(uuid: uuid1, mac: rawMAC)!
let macRef2 = DiagnosticDeviceRef.make(uuid: uuid2, mac: rawMAC.lowercased())!
check(macRef1 == macRef2, "Same MAC with different UUIDs must produce a stable device reference")
check(macRef1.hasPrefix("d") && macRef1.count == 17, "Device reference must be a short fixed-width hash")
check(!macRef1.lowercased().contains("aa:bb"), "Device reference must not contain the raw MAC")
let uuidRef1 = DiagnosticDeviceRef.make(uuid: uuid1, mac: nil)!
let uuidRef2 = DiagnosticDeviceRef.make(uuid: uuid1, mac: nil)!
check(uuidRef1 == uuidRef2, "UUID fallback must be deterministic")
check(uuidRef1 != macRef1, "MAC-based reference must differ from UUID-only reference")
check(!uuidRef1.contains(rawUUID.lowercased()), "Device reference must not contain the raw UUID")
check(DiagnosticDeviceRef.make(uuid: nil, mac: nil) == nil, "Missing identifiers must not produce a reference")
check(DiagnosticDeviceRef.make(uuid: nil, mac: rawMAC) == macRef1, "MAC alone is sufficient for a stable reference")

// Ring buffer keeps the newest events in chronological order and enforces its cap.
let ring = DiagnosticLog(maxEvents: 3)
for index in 1...5 {
    ring.log(.app, "event_\(index)")
}
let ringSnapshot = ring.snapshot()
check(ringSnapshot.count == 3, "Ring buffer must enforce its maximum size")
check(ringSnapshot.map(\.event) == ["event_3", "event_4", "event_5"], "Ring buffer must keep the newest events in order")
check(ringSnapshot[0].timestamp <= ringSnapshot[1].timestamp &&
      ringSnapshot[1].timestamp <= ringSnapshot[2].timestamp,
      "Snapshot must preserve chronological order")
ring.removeAll()
check(ring.snapshot().isEmpty, "removeAll must clear the buffer")

let clampedRing = DiagnosticLog(maxEvents: 0)
clampedRing.log(.app, "first")
clampedRing.log(.app, "second")
let clampedSnapshot = clampedRing.snapshot()
check(clampedSnapshot.count == 1 && clampedSnapshot[0].event == "second",
      "Ring buffer size must be clamped to at least one event")

// RSSI is optional and invalid values are normalized to nil.
let rssiLog = DiagnosticLog(maxEvents: 10)
for (index, value) in [0, 1, 127, -127, -200, -64].enumerated() {
    rssiLog.log(.presence, "sample_\(index)", rssi: value)
}
let rssiSnapshot = rssiLog.snapshot()
for index in 0..<5 {
    check(rssiSnapshot[index].rssi == nil, "Invalid RSSI values must be normalized to nil")
}
check(rssiSnapshot[5].rssi == -64, "Valid negative RSSI must be preserved")

// Stored and serialized events never contain raw UUID/MAC identifiers.
let privacyLog = DiagnosticLog()
privacyLog.log(.presence, "close",
               deviceUUID: uuid1,
               deviceMAC: rawMAC,
               rssi: -64,
               result: "close",
               details: "macResolved=true")
let privacySnapshot = privacyLog.snapshot()
let encoded = try! JSONEncoder().encode(privacySnapshot)
let encodedText = String(data: encoded, encoding: .utf8)!
check(!encodedText.contains(rawMAC) && !encodedText.contains(rawMAC.lowercased()),
      "Serialized events must not contain raw MAC addresses")
check(!encodedText.contains(rawUUID) && !encodedText.contains(rawUUID.lowercased()),
      "Serialized events must not contain raw UUIDs")
check(privacySnapshot[0].deviceRef == macRef1, "Stored device reference must match the stable hash")

// Event text is sanitized before it enters the buffer.
let sanitizedLog = DiagnosticLog()
sanitizedLog.log(.lock, "lock\nforged", details: "line1\r\nline2\tend")
let sanitizedEvent = sanitizedLog.snapshot()[0]
check(!sanitizedEvent.event.contains("\n"), "Event names must not contain line breaks")
check(sanitizedEvent.details == "line1  line2 end", "Details must be flattened to one line")

// Exported .log is a single human-readable file with metadata, settings, devices, and ordered events.
let utc = TimeZone(secondsFromGMT: 0)!
let generatedAt = Date(timeIntervalSince1970: 0)
let exportEvents = [
    DiagnosticEvent(timestamp: 60,
                    category: "presence",
                    event: "close",
                    reason: nil,
                    deviceRef: macRef1,
                    rssi: -64,
                    result: "close",
                    details: "filtered=true"),
    DiagnosticEvent(timestamp: 120,
                    category: "lock",
                    event: "lock",
                    reason: "away",
                    deviceRef: macRef1,
                    rssi: -72,
                    result: "requested",
                    details: "status=0"),
    DiagnosticEvent(timestamp: 180,
                    category: "settings",
                    event: "lock_rssi",
                    reason: nil,
                    deviceRef: nil,
                    rssi: nil,
                    result: nil,
                    details: "value=-80")
]
let context = DiagnosticExportContext(
    generatedAt: generatedAt,
    appVersion: "1.2.3",
    build: "45",
    osVersion: "Version 12.6",
    architecture: "arm64",
    settings: [
        DiagnosticKeyValue(key: "lockRSSI", value: "-80"),
        DiagnosticKeyValue(key: "unlockRSSI", value: "-60")
    ],
    devices: [
        DiagnosticExportDevice(ref: macRef1, macResolved: true, hasName: true, lastRSSI: -64)
    ]
)
let logText = DiagnosticExporter.makeLogText(context: context, events: exportEvents, timeZone: utc)
check(logText.hasPrefix("BLEUnlock Diagnostic Log\n"), "Export must use the diagnostic log header")
check(logText.contains("Generated: 1970-01-01T00:00:00.000"), "Export must include a generated timestamp")
check(logText.contains("App: BLEUnlock 1.2.3 (build 45)"), "Export must include app version and build")
check(logText.contains("macOS: Version 12.6"), "Export must include macOS version")
check(logText.contains("Architecture: arm64"), "Export must include architecture")
check(logText.contains("[SETTINGS]\nlockRSSI=-80\nunlockRSSI=-60\n"), "Export must include settings")
check(logText.contains("[DEVICES]\ndevice=\(macRef1) macResolved=true hasName=true rssi=-64\n"),
      "Export must include anonymized device summaries")
check(logText.contains("[EVENTS]\n"), "Export must include an events section")
check(logText.contains("event=lock reason=away device=\(macRef1) rssi=-72 result=requested details=status=0"),
      "Export must preserve structured event fields")
let closeRange = logText.range(of: "event=close")!
let lockRange = logText.range(of: "event=lock ")!
let settingsRange = logText.range(of: "event=lock_rssi")!
check(closeRange.lowerBound < lockRange.lowerBound && lockRange.lowerBound < settingsRange.lowerBound,
      "Export must preserve event order")
check(logText.hasSuffix("\n"), "Export must end with a newline")
check(!logText.contains(rawMAC) && !logText.contains(rawMAC.lowercased()),
      "Exported log must not contain raw MAC addresses")
check(!logText.contains(rawUUID) && !logText.contains(rawUUID.lowercased()),
      "Exported log must not contain raw UUIDs")

let emptyContext = DiagnosticExportContext(
    generatedAt: generatedAt,
    appVersion: "1.2.3",
    build: "45",
    osVersion: "Version 12.6",
    architecture: "arm64",
    settings: [],
    devices: []
)
let emptyLog = DiagnosticExporter.makeLogText(context: emptyContext, events: [], timeZone: utc)
check(emptyLog.contains("[SETTINGS]\n(none)\n"), "Empty settings must render cleanly")
check(emptyLog.contains("[DEVICES]\n(none)\n"), "Empty devices must render cleanly")
check(emptyLog.contains("[EVENTS]\n(none)\n"), "Empty events must render cleanly")

let sanitizedContext = DiagnosticExportContext(
    generatedAt: generatedAt,
    appVersion: "1.2.3\nforged",
    build: "45",
    osVersion: "Version 12.6",
    architecture: "arm64",
    settings: [],
    devices: []
)
let sanitizedExport = DiagnosticExporter.makeLogText(context: sanitizedContext, events: [], timeZone: utc)
check(sanitizedExport.contains("App: BLEUnlock 1.2.3 forged (build 45)"),
      "Export metadata must be flattened to one line")

let filename = DiagnosticExporter.defaultFilename(at: generatedAt, timeZone: utc)
check(filename == "BLEUnlock-Diagnostics-19700101-000000.log",
      "Default export filename must be timestamped and end in .log")

print("Passed \(checks) diagnostics checks")
