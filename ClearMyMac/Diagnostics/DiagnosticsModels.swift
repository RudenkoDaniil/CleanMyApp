// DiagnosticsModels.swift
// Моделі для категорії Diagnostics.

import Foundation

// MARK: - Boot Time

struct BootEntry: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let duration: TimeInterval      // секунди до повної готовності
    let kernelTime: TimeInterval    // час ядра
    let userSpaceTime: TimeInterval // час user space
    var durationFormatted: String {
        String(format: "%.1f sec", duration)
    }
}

struct BootSlowItem: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let duration: TimeInterval
    let category: String  // "kernel", "launchd", "login", "app"
    var durationFormatted: String { String(format: "%.2f sec", duration) }
}

struct BootTimeOutput: Sendable {
    let lastBootDate: Date
    let totalBootTime: TimeInterval
    let kernelBootTime: TimeInterval
    let slowItems: [BootSlowItem]
    let recentBoots: [BootEntry]
    var totalFormatted: String { String(format: "%.1f sec", totalBootTime) }
}

// MARK: - Energy & Power

struct EnergyAppItem: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let bundleID: String
    let avgEnergyImpact: Double   // 0–100
    let wakeCount: Int
    let cpuTime: TimeInterval
    var impactLevel: EnergyImpact {
        if avgEnergyImpact > 50 { return .high }
        if avgEnergyImpact > 20 { return .medium }
        return .low
    }
}

enum EnergyImpact: String, Sendable {
    case high   = "High"
    case medium = "Medium"
    case low    = "Low"
}

struct WakeReason: Identifiable, Sendable {
    let id = UUID()
    let date: Date
    let reason: String
    let source: String    // "bluetooth", "network", "rtc", "user", "unknown"
    var sourceIcon: String {
        switch source.lowercased() {
        case "bluetooth": return "bluetooth"
        case "network":   return "network"
        case "rtc":       return "clock"
        case "user":      return "person.fill"
        default:          return "questionmark.circle"
        }
    }
}

struct EnergyOutput: Sendable {
    let topEnergyApps: [EnergyAppItem]
    let wakeReasons: [WakeReason]
    let avgWakesPerNight: Double
    let totalWakesLastWeek: Int
    let batterySaverRecommendations: [String]
}

// MARK: - Suspicious Processes

struct SuspiciousProcess: Identifiable, Sendable {
    let id = UUID()
    let pid: Int32
    let name: String
    let path: String
    let user: String
    let memoryBytes: Int64
    let cpuPercent: Double
    let isSigned: Bool
    let signedBy: String?         // "Apple", "Developer ID: ...", nil = unsigned
    let isListeningNetwork: Bool
    let openPorts: [Int]
    let suspicionReasons: [String]
    var riskLevel: RiskLevel {
        if suspicionReasons.count >= 3 { return .high }
        if suspicionReasons.count >= 1 { return .medium }
        return .low
    }
}

enum RiskLevel: String, Sendable {
    case high   = "High"
    case medium = "Medium"
    case low    = "Low"
}

struct SuspiciousProcessOutput: Sendable {
    let processes: [SuspiciousProcess]
    let totalScanned: Int
    let unsignedCount: Int
    let networkListeningCount: Int
}

// MARK: - Login Items Audit

struct LoginItemAudit: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let path: String
    let bundleID: String?
    let isEnabled: Bool
    let isSigned: Bool
    let signedBy: String?
    let signatureValid: Bool
    let codesignOutput: String
    let riskLevel: RiskLevel
    let riskReasons: [String]
}

// MARK: - Open Ports

struct OpenPort: Identifiable, Sendable {
    let id = UUID()
    let port: Int
    let proto: String         // "TCP", "UDP"
    let state: String         // "LISTEN", "ESTABLISHED"
    let processName: String
    let pid: Int32
    let localAddress: String
    let remoteAddress: String?
    var isWellKnown: Bool { port < 1024 }
    var serviceDescription: String { knownServices[port] ?? "Unknown service" }

    private let knownServices: [Int: String] = [
        22: "SSH", 80: "HTTP", 443: "HTTPS", 3000: "Dev server",
        3306: "MySQL", 5432: "PostgreSQL", 5000: "Flask/dev",
        8080: "HTTP Alt", 8443: "HTTPS Alt", 27017: "MongoDB",
        6379: "Redis", 11434: "Ollama", 4000: "Dev server",
    ]
}

struct OpenPortsOutput: Sendable {
    let ports: [OpenPort]
    let listeningCount: Int
    let establishedCount: Int
    let suspiciousPorts: [OpenPort]  // нестандартні порти або невідомі процеси
}

// MARK: - Disk I/O

struct DiskIOProcess: Identifiable, Sendable {
    let id = UUID()
    let pid: Int32
    let name: String
    let readBytesPerSec: Int64
    let writeBytesPerSec: Int64
    let totalReadBytes: Int64
    let totalWriteBytes: Int64
    var readFormatted: String { formatIO(readBytesPerSec) + "/s" }
    var writeFormatted: String { formatIO(writeBytesPerSec) + "/s" }
    var totalReadFormatted: String { ByteCountFormatter.string(fromByteCount: totalReadBytes, countStyle: .file) }
    var totalWriteFormatted: String { ByteCountFormatter.string(fromByteCount: totalWriteBytes, countStyle: .file) }

    private func formatIO(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

struct DiskIOOutput: Sendable {
    let processes: [DiskIOProcess]
    let totalReadPerSec: Int64
    let totalWritePerSec: Int64
    var totalReadFormatted: String {
        ByteCountFormatter.string(fromByteCount: totalReadPerSec, countStyle: .file) + "/s"
    }
    var totalWriteFormatted: String {
        ByteCountFormatter.string(fromByteCount: totalWritePerSec, countStyle: .file) + "/s"
    }
}
