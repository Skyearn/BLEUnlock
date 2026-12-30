import Foundation
import os

enum DiagnosticCategory: String, Codable, Hashable {
    case app
    case system
    case ble
    case presence
    case lock
    case unlock
    case identity
    case settings
    case permissions
}

enum DiagnosticLevel: String, Codable {
    case debug
    case info
    case notice
    case error

    var osLogType: OSLogType {
        switch self {
        case .debug: return .debug
        case .info: return .info
        case .notice: return .default
        case .error: return .error
        }
    }
}

struct DiagnosticEvent: Codable, Equatable {
    let timestamp: TimeInterval
    let category: String
    let event: String
    let reason: String?
    let deviceRef: String?
    let rssi: Int?
    let result: String?
    let details: String?
}

enum DiagnosticDeviceRef {
    /// Stable, short reference for correlating events without exporting MAC/UUID/name.
    /// MAC is preferred so the reference stays stable across CoreBluetooth UUID rotation.
    static func make(uuid: UUID?, mac: String?) -> String? {
        let normalizedMAC = mac?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let seed: String
        if let mac = normalizedMAC, !mac.isEmpty {
            seed = "mac:" + mac
        } else if let uuid = uuid {
            seed = "uuid:" + uuid.uuidString.lowercased()
        } else {
            return nil
        }

        var hash: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        let hex = String(hash, radix: 16)
        return "d" + String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }
}

final class DiagnosticLog {
    static let shared = DiagnosticLog()

    private let lock = NSLock()
    private var events: [DiagnosticEvent] = []
    private let maxEvents: Int

    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.github.Skyearn.BLEUnlock"

    init(maxEvents: Int = 400) {
        self.maxEvents = max(1, maxEvents)
    }

    func log(_ category: DiagnosticCategory,
             _ event: String,
             reason: String? = nil,
             deviceUUID: UUID? = nil,
             deviceMAC: String? = nil,
             rssi: Int? = nil,
             result: String? = nil,
             details: String? = nil,
             level: DiagnosticLevel = .info) {
        let item = DiagnosticEvent(
            timestamp: Date().timeIntervalSince1970,
            category: category.rawValue,
            event: sanitizeForSingleLine(event),
            reason: nonEmpty(sanitizeForSingleLine(reason)),
            deviceRef: DiagnosticDeviceRef.make(uuid: deviceUUID, mac: deviceMAC),
            rssi: Self.normalizedRSSI(rssi),
            result: nonEmpty(sanitizeForSingleLine(result)),
            details: nonEmpty(sanitizeForSingleLine(details))
        )

        lock.lock()
        events.append(item)
        if events.count > maxEvents {
            events.removeFirst(events.count - maxEvents)
        }
        lock.unlock()

        let message = Self.format(item)
        let log = OSLog(subsystem: Self.subsystem, category: category.rawValue)
        if #available(macOS 11.0, *) {
            let logger = Logger(log)
            switch level {
            case .debug:
                logger.debug("\(message, privacy: .public)")
            case .info:
                logger.info("\(message, privacy: .public)")
            case .notice:
                logger.notice("\(message, privacy: .public)")
            case .error:
                logger.error("\(message, privacy: .public)")
            }
        } else {
            // macOS 10.13 compatible privacy-aware C API.
            os_log("%{public}@", log: log, type: level.osLogType, message as NSString)
        }
    }

    func snapshot() -> [DiagnosticEvent] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }

    func removeAll() {
        lock.lock()
        events.removeAll()
        lock.unlock()
    }

    private static func normalizedRSSI(_ rssi: Int?) -> Int? {
        guard let rssi = rssi, (-126..<0).contains(rssi) else { return nil }
        return rssi
    }

    private static func format(_ item: DiagnosticEvent) -> String {
        var fields = ["event=\(item.event)"]
        if let reason = item.reason, !reason.isEmpty { fields.append("reason=\(reason)") }
        if let deviceRef = item.deviceRef { fields.append("device=\(deviceRef)") }
        if let rssi = item.rssi { fields.append("rssi=\(rssi)") }
        if let result = item.result, !result.isEmpty { fields.append("result=\(result)") }
        if let details = item.details, !details.isEmpty { fields.append("details=\(details)") }
        return "[BLEUnlock][\(item.category)] " + fields.joined(separator: " ")
    }
}

struct DiagnosticKeyValue: Equatable {
    let key: String
    let value: String
}

struct DiagnosticExportDevice: Equatable {
    let ref: String
    let macResolved: Bool
    let hasName: Bool
    let lastRSSI: Int?
}

struct DiagnosticExportContext: Equatable {
    let generatedAt: Date
    let appVersion: String
    let build: String
    let osVersion: String
    let architecture: String
    let settings: [DiagnosticKeyValue]
    let devices: [DiagnosticExportDevice]
}

enum DiagnosticSystemInfo {
    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "unknown"
    }

    static var build: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "unknown"
    }

    static var osVersion: String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }
}

enum DiagnosticExporter {
    static func defaultFilename(at date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "BLEUnlock-Diagnostics-\(formatter.string(from: date)).log"
    }

    static func makeLogText(context: DiagnosticExportContext,
                            events: [DiagnosticEvent],
                            timeZone: TimeZone = .current) -> String {
        var lines: [String] = []
        lines.append("BLEUnlock Diagnostic Log")
        lines.append("Generated: \(timestamp(context.generatedAt, timeZone: timeZone))")
        lines.append("App: BLEUnlock \(sanitizeForSingleLine(context.appVersion)) (build \(sanitizeForSingleLine(context.build)))")
        lines.append("macOS: \(sanitizeForSingleLine(context.osVersion))")
        lines.append("Architecture: \(sanitizeForSingleLine(context.architecture))")
        lines.append("")

        lines.append("[SETTINGS]")
        if context.settings.isEmpty {
            lines.append("(none)")
        } else {
            for item in context.settings {
                lines.append("\(sanitizeForSingleLine(item.key))=\(sanitizeForSingleLine(item.value))")
            }
        }
        lines.append("")

        lines.append("[DEVICES]")
        if context.devices.isEmpty {
            lines.append("(none)")
        } else {
            for device in context.devices {
                let rssi = device.lastRSSI.map(String.init) ?? "unavailable"
                lines.append("device=\(sanitizeForSingleLine(device.ref)) macResolved=\(device.macResolved) hasName=\(device.hasName) rssi=\(rssi)")
            }
        }
        lines.append("")

        lines.append("[EVENTS]")
        if events.isEmpty {
            lines.append("(none)")
        } else {
            for event in events {
                var fields = [
                    timestamp(Date(timeIntervalSince1970: event.timestamp), timeZone: timeZone),
                    "category=\(sanitizeForSingleLine(event.category))",
                    "event=\(sanitizeForSingleLine(event.event))"
                ]
                if let reason = event.reason, !reason.isEmpty {
                    fields.append("reason=\(sanitizeForSingleLine(reason))")
                }
                if let deviceRef = event.deviceRef, !deviceRef.isEmpty {
                    fields.append("device=\(sanitizeForSingleLine(deviceRef))")
                }
                if let rssi = event.rssi {
                    fields.append("rssi=\(rssi)")
                }
                if let result = event.result, !result.isEmpty {
                    fields.append("result=\(sanitizeForSingleLine(result))")
                }
                if let details = event.details, !details.isEmpty {
                    fields.append("details=\(sanitizeForSingleLine(details))")
                }
                lines.append(fields.joined(separator: " "))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func timestamp(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX"
        return formatter.string(from: date)
    }
}

private func sanitizeForSingleLine(_ value: String?) -> String {
    guard let value = value else { return "" }
    return value
        .replacingOccurrences(of: "\r", with: " ")
        .replacingOccurrences(of: "\n", with: " ")
        .replacingOccurrences(of: "\t", with: " ")
}

private func nonEmpty(_ value: String?) -> String? {
    guard let value = value, !value.isEmpty else { return nil }
    return value
}
