// MARK: - Domain Models
// Чисті Swift-структури без будь-яких залежностей від фреймворків.
// Ці моделі живуть тільки в Domain і використовуються на всіх шарах.

import Foundation

// MARK: - FileItem
public struct FileItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let name: String
    public let size: Int64
    public let createdAt: Date
    public let modifiedAt: Date
    public let kind: FileKind
    public let isSymlink: Bool

    public init(
        id: UUID = UUID(),
        url: URL,
        name: String,
        size: Int64,
        createdAt: Date,
        modifiedAt: Date,
        kind: FileKind,
        isSymlink: Bool = false
    ) {
        self.id = id
        self.url = url
        self.name = name
        self.size = size
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.kind = kind
        self.isSymlink = isSymlink
    }

    public var sizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

public enum FileKind: String, Sendable, Hashable {
    case cache
    case log
    case temp
    case appSupport
    case download
    case document
    case media
    case archive
    case binary
    case other

    public var displayName: String { rawValue.capitalized }
}

// MARK: - FileAttributes
public struct FileAttributes: Sendable {
    public let size: Int64
    public let createdAt: Date
    public let modifiedAt: Date
    public let permissions: UInt16
    public let ownerUID: UInt32
    public let isDirectory: Bool
}

// MARK: - FileEnumerationOptions
public struct FileEnumerationOptions: Sendable {
    public var skipHiddenFiles: Bool
    public var followSymlinks: Bool
    public var maxDepth: Int?
    public var minimumSize: Int64?
    public var olderThan: Date?
    public var fileKindFilter: Set<FileKind>?

    public static let `default` = FileEnumerationOptions(
        skipHiddenFiles: false,
        followSymlinks: false,
        maxDepth: nil,
        minimumSize: nil,
        olderThan: nil,
        fileKindFilter: nil
    )
}

// MARK: - MemoryInfo
public struct MemoryInfo: Sendable {
    public let totalBytes: Int64
    public let usedBytes: Int64
    public let freeBytes: Int64
    public let cachedBytes: Int64
    public let pressureLevel: MemoryPressure

    public var usagePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes) * 100
    }
}

public enum MemoryPressure: String, Sendable {
    case normal, warning, critical
}

// MARK: - CPUInfo
public struct CPUInfo: Sendable {
    public let coreCount: Int
    public let usagePercent: Double       // загальний %
    public let usagePerCore: [Double]     // % кожного ядра
    public let modelName: String
    public let isAppleSilicon: Bool
}

// MARK: - DiskInfo
public struct DiskInfo: Sendable {
    public let name: String
    public let mountPoint: URL
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let usedBytes: Int64
    public let fileSystemType: String
    public let smart: SMARTStatus?

    public var usagePercent: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes) * 100
    }
}

public struct SMARTStatus: Sendable {
    public let isHealthy: Bool
    public let temperature: Int?          // Celsius
    public let reallocatedSectors: Int?
    public let powerOnHours: Int?
    public let rawAttributes: [String: Int64]
}

// MARK: - ProcessInfo
public struct RunningProcessInfo: Identifiable, Sendable {
    public let id: Int32                  // PID
    public let name: String
    public let bundleIdentifier: String?
    public let cpuUsage: Double
    public let memoryBytes: Int64
    public let isResponding: Bool
    public let startedAt: Date?
}


// MARK: - AppInfo
public struct AppInfo: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let bundleIdentifier: String
    public let version: String
    public let url: URL
    public let sizeBytes: Int64
    public let lastUsed: Date?
    public let isSystemApp: Bool
}

// MARK: - StartupItem
public struct StartupItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let label: String
    public let displayName: String
    public let executablePath: String?
    public let kind: StartupKind
    public let isEnabled: Bool
    public let plistURL: URL?
    public let associatedBundleID: String?
}

public enum StartupKind: String, Sendable {
    case loginItem     = "Login Item"
    case launchAgent   = "Launch Agent"
    case launchDaemon  = "Launch Daemon"
}

// MARK: - PermissionStatus
public enum PermissionStatus: String, Sendable {
    case authorized
    case denied
    case notDetermined
    case restricted
}

/*
// MARK: - AppPermissionEntry
struct AppPermissionEntry: Identifiable, Sendable {
    public let id: UUID
    public let appName: String
    public let bundleIdentifier: String
    public let permission: SystemPermission
    public let status: PermissionStatus
    public let lastModified: Date?
}
 */
