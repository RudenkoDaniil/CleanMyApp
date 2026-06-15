// ScanResult.swift
import Foundation
import SwiftUI

enum ScanResultData {
    // Clean
    case junkFiles(items: [FileItem], totalSize: Int64, trashItems: [RichFileItem], trashSize: Int64)
    case largeFiles(output: SmartScanOutput)
    case duplicates(groups: [[FileItem]], wastedBytes: Int64)
    // Apps
    case apps(list: [AppInfo], totalSize: Int64)
    case startupItems(items: [StartupItem], enabledCount: Int)
    // System
    case memory(info: MemoryInfo)
    case disk(info: DiskInfo)
    case battery(macBook: DeviceBatteryInfo?, connected: [DeviceBatteryInfo])
    // Storage (нова категорія)
    case emailAttachments(attachments: [EmailAttachmentsUseCase.AttachmentItem], totalSize: Int64, duplicatesSize: Int64)
    case browserCache(items: [BrowserCacheUseCase.BrowserCacheItem], totalSize: Int64, byBrowser: [String: Int64])
    case iosBackups(backups: [iOSBackupsUseCase.BackupItem], totalSize: Int64, oldSize: Int64)
    case xcodeBloat(items: [XcodeBloatUseCase.XcodeItem], totalSize: Int64, safeSize: Int64)
    case timeMachine(output: TimeMachineUseCase.Output)
    // Security
    case privacy(summaries: [PrivacySummaryItem], hasFullDiskAccess: Bool)
    case security(result: SecurityCheckResult)
    // Network
    case network(scan: NetworkScanResult)
    // AI
    case assistant(available: Bool, models: [String])
    // Diagnostics
    case bootTime(output: BootTimeOutput)
    case energy(output: EnergyOutput)
    case suspiciousProcesses(output: SuspiciousProcessOutput)
    case loginItemsAudit(audits: [LoginItemAudit])
    case openPorts(output: OpenPortsOutput)
    case diskIO(output: DiskIOOutput)
}
 
struct PrivacySummaryItem: Identifiable {
    let id = UUID()
    let permission: SystemPermission
    let status: PermissionStatus
}



import Foundation

// MARK: - EmailAttachmentsUseCase

final class EmailAttachmentsUseCase {

    struct AttachmentItem: Identifiable, Sendable {
        let id: UUID
        let url: URL
        let name: String
        let sizeBytes: Int64
        let messageSubject: String
        let senderEmail: String
        let dateSaved: Date
        var sizeFormatted: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }
    }

    struct Output {
        let attachments: [AttachmentItem]
        let totalSize: Int64
        let duplicatesInDownloads: [AttachmentItem]  // файли що вже є в Downloads
        let duplicatesSize: Int64
    }

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> Output {
        let home = SmartFileScanner.realHomeDirectory()
        let mailDir = home.appendingPathComponent("Library/Mail")
        let downloadsDir = home.appendingPathComponent("Downloads")
        let fm = FileManager.default

        guard fm.fileExists(atPath: mailDir.path) else {
            return Output(attachments: [], totalSize: 0, duplicatesInDownloads: [], duplicatesSize: 0)
        }

        onProgress(0.05, "Scanning Mail attachments...")

        // Збираємо імена файлів з Downloads для порівняння
        var downloadFileNames = Set<String>()
        if let contents = try? fm.contentsOfDirectory(atPath: downloadsDir.path) {
            downloadFileNames = Set(contents.map { $0.lowercased() })
        }

        var attachments: [AttachmentItem] = []
        var totalSize: Int64 = 0
        var count = 0

        // Mail зберігає вкладення в V10/*/Attachments/
        let mailEnumerator = fm.enumerator(
            at: mailDir,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        // Знаходимо папки Attachments
        var attachmentDirs: [URL] = []
        if let enumerator = fm.enumerator(at: mailDir,
            includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                if url.lastPathComponent == "Attachments",
                   (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    attachmentDirs.append(url)
                }
            }
        }

        onProgress(0.2, "Found \(attachmentDirs.count) attachment folders...")

        for (idx, dir) in attachmentDirs.enumerated() {
            let fraction = 0.2 + 0.7 * Double(idx) / Double(max(1, attachmentDirs.count))
            onProgress(fraction, dir.path)

            guard let contents = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for case let fileURL as URL in contents {
                guard let res = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .isRegularFileKey]),
                      res.isRegularFile == true
                else { continue }

                let size = Int64(res.fileSize ?? 0)
                guard size > 10_000 else { continue } // пропускаємо < 10KB

                // Витягуємо subject/sender з шляху Mail
                let pathComponents = fileURL.pathComponents
                let subject = pathComponents.dropLast(2).last ?? "Unknown"

                let item = AttachmentItem(
                    id: UUID(),
                    url: fileURL,
                    name: fileURL.lastPathComponent,
                    sizeBytes: size,
                    messageSubject: subject,
                    senderEmail: "",
                    dateSaved: res.creationDate ?? Date()
                )
                attachments.append(item)
                totalSize += size
                count += 1
            }
        }

        onProgress(0.95, "Checking for duplicates in Downloads...")

        // Знаходимо дублікати в Downloads
        let duplicates = attachments.filter {
            downloadFileNames.contains($0.name.lowercased())
        }
        let duplicatesSize = duplicates.reduce(0) { $0 + $1.sizeBytes }

        onProgress(1.0, "")
        return Output(
            attachments: attachments.sorted { $0.sizeBytes > $1.sizeBytes },
            totalSize: totalSize,
            duplicatesInDownloads: duplicates,
            duplicatesSize: duplicatesSize
        )
    }
}

// MARK: - BrowserCacheUseCase

final class BrowserCacheUseCase {

    struct BrowserCacheItem: Identifiable, Sendable {
        let id: UUID
        let browser: String
        let cacheType: CacheType
        let url: URL
        let sizeBytes: Int64
        var sizeFormatted: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }

        enum CacheType: String, Sendable {
            case httpCache    = "HTTP Cache"
            case mediaCache   = "Media Cache"
            case databases    = "Databases"
            case cookies      = "Cookies"
            case localStorage = "Local Storage"
            case other        = "Other"
        }
    }

    struct Output {
        let items: [BrowserCacheItem]
        let totalSize: Int64
        let byBrowser: [String: Int64]
    }

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> Output {
        let home = SmartFileScanner.realHomeDirectory()
        var items: [BrowserCacheItem] = []

        let browserPaths: [(browser: String, paths: [(url: URL, type: BrowserCacheItem.CacheType)])] = [
            ("Safari", [
                (home.appendingPathComponent("Library/Caches/com.apple.Safari/fsCachedData"), .httpCache),
                (home.appendingPathComponent("Library/Caches/com.apple.Safari"), .httpCache),
                (home.appendingPathComponent("Library/Safari/LocalStorage"), .localStorage),
                (home.appendingPathComponent("Library/Safari/Databases"), .databases),
            ]),
            ("Chrome", [
                (home.appendingPathComponent("Library/Caches/Google/Chrome/Default/Cache"), .httpCache),
                (home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Service Worker/CacheStorage"), .httpCache),
                (home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Local Storage"), .localStorage),
                (home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Databases"), .databases),
                (home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Media Cache"), .mediaCache),
            ]),
            ("Firefox", [
                (home.appendingPathComponent("Library/Caches/Firefox"), .httpCache),
                (home.appendingPathComponent("Library/Application Support/Firefox/Profiles"), .other),
            ]),
            ("Edge", [
                (home.appendingPathComponent("Library/Caches/Microsoft Edge/Default/Cache"), .httpCache),
                (home.appendingPathComponent("Library/Application Support/Microsoft Edge/Default/Local Storage"), .localStorage),
            ]),
            ("Brave", [
                (home.appendingPathComponent("Library/Caches/BraveSoftware/Brave-Browser/Default/Cache"), .httpCache),
                (home.appendingPathComponent("Library/Application Support/BraveSoftware/Brave-Browser/Default/Local Storage"), .localStorage),
            ]),
        ]

        let total = browserPaths.count
        for (idx, (browser, paths)) in browserPaths.enumerated() {
            onProgress(Double(idx) / Double(total), "Scanning \(browser)...")
            for (pathURL, cacheType) in paths {
                guard FileManager.default.fileExists(atPath: pathURL.path) else { continue }
                let size = await Task.detached {
                    self.dirSize(pathURL)
                }.value
                guard size > 0 else { continue }
                items.append(BrowserCacheItem(
                    id: UUID(), browser: browser, cacheType: cacheType,
                    url: pathURL, sizeBytes: size
                ))
            }
        }

        let totalSize = items.reduce(0) { $0 + $1.sizeBytes }
        var byBrowser: [String: Int64] = [:]
        for item in items {
            byBrowser[item.browser, default: 0] += item.sizeBytes
        }

        onProgress(1.0, "")
        return Output(
            items: items.sorted { $0.sizeBytes > $1.sizeBytes },
            totalSize: totalSize,
            byBrowser: byBrowser
        )
    }

    private func dirSize(_ url: URL) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]) else { return 0 }
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}

// MARK: - iOSBackupsUseCase

final class iOSBackupsUseCase {

    struct BackupItem: Identifiable, Sendable {
        let id: UUID
        let deviceName: String
        let deviceModel: String
        let iOSVersion: String
        let lastBackupDate: Date
        let sizeBytes: Int64
        let url: URL
        let isEncrypted: Bool
        var sizeFormatted: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }
        var lastBackupFormatted: String {
            lastBackupDate.formatted(date: .abbreviated, time: .shortened)
        }
        var isOld: Bool {
            Calendar.current.dateComponents([.day], from: lastBackupDate, to: Date()).day ?? 0 > 90
        }
    }

    struct Output {
        let backups: [BackupItem]
        let totalSize: Int64
        let oldBackupsSize: Int64  // > 90 днів
    }

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> Output {
        let home = SmartFileScanner.realHomeDirectory()
        let backupRoot = home.appendingPathComponent(
            "Library/Application Support/MobileSync/Backup")
        let fm = FileManager.default

        guard fm.fileExists(atPath: backupRoot.path) else {
            return Output(backups: [], totalSize: 0, oldBackupsSize: 0)
        }

        onProgress(0.1, "Finding iOS backups...")

        guard let backupDirs = try? fm.contentsOfDirectory(
            at: backupRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return Output(backups: [], totalSize: 0, oldBackupsSize: 0)
        }

        var backups: [BackupItem] = []
        let total = backupDirs.count

        for (idx, dir) in backupDirs.enumerated() {
            onProgress(0.1 + 0.85 * Double(idx) / Double(max(1, total)),
                       "Reading \(dir.lastPathComponent)...")

            // Читаємо Info.plist щоб отримати метадані пристрою
            let infoPlist = dir.appendingPathComponent("Info.plist")
            var deviceName = "Unknown Device"
            var deviceModel = ""
            var iOSVersion = ""
            var lastBackup = Date(timeIntervalSince1970: 0)
            var encrypted = false

            if let info = NSDictionary(contentsOf: infoPlist) {
                deviceName  = info["Device Name"] as? String ?? "Unknown Device"
                deviceModel = info["Product Type"] as? String ?? ""
                iOSVersion  = info["Product Version"] as? String ?? ""
                encrypted   = info["IsEncrypted"] as? Bool ?? false
                if let d = info["Last Backup Date"] as? Date { lastBackup = d }
            }

            // Розмір бекапу через du
            let size = await Task.detached {
                let scanner = SmartFileScanner()
                return scanner.duSize(dir.path)
            }.value

            backups.append(BackupItem(
                id: UUID(),
                deviceName: deviceName,
                deviceModel: deviceModel,
                iOSVersion: iOSVersion,
                lastBackupDate: lastBackup,
                sizeBytes: size,
                url: dir,
                isEncrypted: encrypted
            ))
        }

        backups.sort { $0.sizeBytes > $1.sizeBytes }
        let totalSize = backups.reduce(0) { $0 + $1.sizeBytes }
        let oldSize   = backups.filter { $0.isOld }.reduce(0) { $0 + $1.sizeBytes }

        onProgress(1.0, "")
        return Output(backups: backups, totalSize: totalSize, oldBackupsSize: oldSize)
    }
}

// MARK: - XcodeBloatUseCase

final class XcodeBloatUseCase {

    struct XcodeItem: Identifiable, Sendable {
        let id: UUID
        let name: String
        let kind: ItemKind
        let url: URL
        let sizeBytes: Int64
        let isSafeToDelete: Bool
        let detail: String
        var sizeFormatted: String {
            ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        }

        enum ItemKind: String, Sendable {
            case derivedData      = "Derived Data"
            case simulatorRuntime = "Simulator Runtime"
            case simulatorDevices = "Simulator Devices"
            case deviceSupport    = "Device Support"
            case archives         = "Archives"
            case docsets          = "Documentation"
            case coreSimCache     = "CoreSimulator Cache"
        }
    }

    struct Output {
        let items: [XcodeItem]
        let totalSize: Int64
        let safeToDeleteSize: Int64
    }

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> Output {
        let home = SmartFileScanner.realHomeDirectory()
        let fm = FileManager.default

        let entries: [(String, XcodeItem.ItemKind, Bool, String)] = [
            ("Library/Developer/Xcode/DerivedData",
             .derivedData, true, "Rebuilt automatically on next build"),
            ("Library/Developer/CoreSimulator/Caches/dyld",
             .coreSimCache, true, "Simulator dyld cache — regenerated automatically"),
            ("Library/Developer/Xcode/iOS DeviceSupport",
             .deviceSupport, true, "Debug symbols — re-downloaded when device connects"),
            ("Library/Developer/Xcode/watchOS DeviceSupport",
             .deviceSupport, true, "Apple Watch debug symbols"),
            ("Library/Developer/Xcode/visionOS DeviceSupport",
             .deviceSupport, true, "Vision Pro debug symbols"),
            ("Library/Developer/Xcode/Archives",
             .archives, false, "App archives — delete only old versions"),
            ("Library/Developer/Xcode/DocumentationCache",
             .docsets, true, "Cached developer docs — re-downloaded automatically"),
        ]

        var items: [XcodeItem] = []
        let total = entries.count

        for (idx, (relPath, kind, safe, detail)) in entries.enumerated() {
            let url = home.appendingPathComponent(relPath)
            onProgress(Double(idx) / Double(total), "Scanning \(url.lastPathComponent)...")
            guard fm.fileExists(atPath: url.path) else { continue }

            let size = await Task.detached {
                SmartFileScanner().duSize(url.path)
            }.value
            guard size > 1_000_000 else { continue } // пропускаємо < 1MB

            items.append(XcodeItem(
                id: UUID(), name: url.lastPathComponent,
                kind: kind, url: url, sizeBytes: size,
                isSafeToDelete: safe, detail: detail
            ))
        }

        // Simulator Runtimes — по версіях (кожен ~5GB)
        onProgress(0.8, "Scanning simulator runtimes...")
        let runtimePaths = [
            home.appendingPathComponent("Library/Developer/CoreSimulator/Volumes"),
            URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes"),
        ]
        for runtimeDir in runtimePaths {
            guard fm.fileExists(atPath: runtimeDir.path),
                  let runtimes = try? fm.contentsOfDirectory(
                    at: runtimeDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: []) else { continue }
            for runtime in runtimes {
                let size = await Task.detached {
                    SmartFileScanner().duSize(runtime.path)
                }.value
                guard size > 1_000_000 else { continue }
                items.append(XcodeItem(
                    id: UUID(), name: runtime.lastPathComponent,
                    kind: .simulatorRuntime, url: runtime, sizeBytes: size,
                    isSafeToDelete: false,
                    detail: "iOS Simulator runtime — delete if you don't test on this version"
                ))
            }
        }

        items.sort { $0.sizeBytes > $1.sizeBytes }
        let totalSize   = items.reduce(0) { $0 + $1.sizeBytes }
        let safeSize    = items.filter { $0.isSafeToDelete }.reduce(0) { $0 + $1.sizeBytes }

        onProgress(1.0, "")
        return Output(items: items, totalSize: totalSize, safeToDeleteSize: safeSize)
    }
}

// MARK: - TimeMachineUseCase

final class TimeMachineUseCase {

    struct BackupDest: Identifiable, Sendable {
        let id: UUID
        let name: String
        let volumePath: String
        let totalBytes: Int64
        let usedBytes: Int64
        let freeBytes: Int64
        var usagePercent: Double {
            totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) * 100 : 0
        }
    }

    struct Output {
        let isEnabled: Bool
        let lastBackupDate: Date?
        let nextBackupDate: Date?
        let destinations: [BackupDest]
        let excludedPaths: [String]
        let latestBackupSize: Int64
        let status: String          // "Idle", "Backing Up", "Not configured"
        let lastBackupFormatted: String
    }

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> Output {
        onProgress(0.1, "Reading Time Machine configuration...")

        // Читаємо plist напряму — швидше ніж tmutil
        let tmPlistPath = "/Library/Preferences/com.apple.TimeMachine.plist"
        var isEnabled = false
        var lastBackup: Date? = nil
        var excludedPaths: [String] = []
        var destinations: [BackupDest] = []

        if let plist = NSDictionary(contentsOfFile: tmPlistPath) {
            isEnabled = plist["AutoBackup"] as? Bool ?? false
            lastBackup = plist["SnapshotDates"] as? Date

            if let excluded = plist["ExcludedVolumeUUIDs"] as? [String] {
                excludedPaths = excluded
            }
            // Excluded paths
            if let excludedItems = plist["ExcludedItems"] as? [[String: Any]] {
                let paths = excludedItems.compactMap { $0["URL"] as? String }
                excludedPaths.append(contentsOf: paths)
            }
        }

        onProgress(0.4, "Reading backup destinations...")

        // tmutil destinationinfo
        let tmutilOutput = await Task.detached {
            self.shell("/usr/bin/tmutil", ["destinationinfo"])
        }.value

        // Парсимо вивід tmutil destinationinfo
        if !tmutilOutput.isEmpty {
            let lines = tmutilOutput.components(separatedBy: "\n")
            var name = ""; var path = ""
            for line in lines {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("Name") { name = t.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) ?? "" }
                if t.hasPrefix("Mount Point") { path = t.components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces) ?? "" }
                if !name.isEmpty && !path.isEmpty {
                    let attrs = try? FileManager.default.attributesOfFileSystem(forPath: path)
                    let total = (attrs?[.systemSize] as? NSNumber)?.int64Value ?? 0
                    let free  = (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
                    destinations.append(BackupDest(
                        id: UUID(), name: name, volumePath: path,
                        totalBytes: total, usedBytes: total - free, freeBytes: free
                    ))
                    name = ""; path = ""
                }
            }
        }

        onProgress(0.7, "Getting last backup info...")

        // Остання дата через tmutil latestbackup
        let latestOutput = await Task.detached {
            self.shell("/usr/bin/tmutil", ["latestbackup"])
        }.value
        let latestPath = latestOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        var latestSize: Int64 = 0

        if !latestPath.isEmpty && FileManager.default.fileExists(atPath: latestPath) {
            // Дата з імені папки (формат: 2024-01-15-143022)
            let folderName = URL(fileURLWithPath: latestPath).lastPathComponent
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd-HHmmss"
            if let d = formatter.date(from: folderName) { lastBackup = d }
        }

        onProgress(0.9, "Calculating status...")

        // Статус через tmutil status
        let statusOutput = await Task.detached {
            self.shell("/usr/bin/tmutil", ["status"])
        }.value
        var status = "Idle"
        if statusOutput.contains("Running = 1") { status = "Backing Up" }
        else if !isEnabled { status = "Not configured" }

        let lastBackupFormatted: String = {
            guard let d = lastBackup else { return "Never" }
            let days = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
            if days == 0 { return "Today" }
            if days == 1 { return "Yesterday" }
            return "\(days) days ago"
        }()

        onProgress(1.0, "")
        return Output(
            isEnabled: isEnabled,
            lastBackupDate: lastBackup,
            nextBackupDate: nil,
            destinations: destinations,
            excludedPaths: excludedPaths.filter { !$0.isEmpty },
            latestBackupSize: latestSize,
            status: status,
            lastBackupFormatted: lastBackupFormatted
        )
    }

    private func shell(_ path: String, _ args: [String]) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            if p.isRunning { p.terminate() }
        }
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}
