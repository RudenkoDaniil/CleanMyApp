// AdvancedUseCases.swift
// ScanDuplicatesUseCase — SHA-256 групування файлів.
// ScanLargeFilesUseCase — пошук файлів за розміром.
// ScanStartupItemsUseCase — читання всіх startup entries.
// ScanPrivacyUseCase — аудит дозволів.
// ScanAppsUseCase — список додатків + залишки.

import Foundation
import CryptoKit

// MARK: - ScanDuplicatesUseCase
final class ScanDuplicatesUseCase {

    private let fileSystemRepo: any FileSystemRepository
    private let cacheRepo: any ScanCacheRepository
    private let cacheKey = "duplicates_scan"

    init(fileSystemRepo: any FileSystemRepository, cacheRepo: any ScanCacheRepository) {
        self.fileSystemRepo = fileSystemRepo
        self.cacheRepo = cacheRepo
    }

    struct Output {
        let groups: [[FileItem]]       // кожна група — дублікати
        let totalWastedBytes: Int64    // скільки можна звільнити (всі крім одного у групі)
        let groupCount: Int
    }

    func execute(
        in directory: URL,
        minimumSizeBytes: Int64 = 1024,   // ігноруємо < 1KB
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> Output {

        // Phase 1: зібрати всі файли
        onProgress(0.0, "Enumerating files...")
        var allFiles: [FileItem] = []
        let options = FileEnumerationOptions(
            skipHiddenFiles: true,
            followSymlinks: false,
            maxDepth: nil,
            minimumSize: minimumSizeBytes,
            olderThan: nil,
            fileKindFilter: nil
        )
        let stream = try await fileSystemRepo.enumerateFiles(at: directory, options: options)
        for try await item in stream {
            allFiles.append(item)
        }

        guard !allFiles.isEmpty else {
            return Output(groups: [], totalWastedBytes: 0, groupCount: 0)
        }

        onProgress(0.3, "Grouping by size...")

        // Phase 2: групуємо за розміром (швидко, без I/O)
        var bySize: [Int64: [FileItem]] = [:]
        for file in allFiles {
            bySize[file.size, default: []].append(file)
        }
        let candidates = bySize.filter { $0.value.count >= 2 }.values.flatMap { $0 }

        onProgress(0.5, "Computing checksums...")

        // Phase 3: SHA-256 для кандидатів
        var byHash: [String: [FileItem]] = [:]
        let total = Double(candidates.count)
        var processed = 0

        for file in candidates {
            let hash = await sha256(url: file.url)
            if let h = hash {
                byHash[h, default: []].append(file)
            }
            processed += 1
            if processed % 10 == 0 {
                onProgress(0.5 + 0.45 * (Double(processed) / total), file.name)
            }
        }

        let groups = byHash.values.filter { $0.count >= 2 }.sorted { $0[0].size > $1[0].size }

        // Wasted = всі дублікати мінус один оригінал з кожної групи
        let wasted = groups.reduce(Int64(0)) { acc, group in
            let keepOne = group.first?.size ?? 0
            return acc + group.reduce(0) { $0 + $1.size } - keepOne
        }

        onProgress(1.0, "")
        return Output(groups: groups, totalWastedBytes: wasted, groupCount: groups.count)
    }

    private func sha256(url: URL) async -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        let digest = SHA256.hash(data: data)
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - ScanLargeFilesUseCase
final class ScanLargeFilesUseCase {

    private let fileSystemRepo: any FileSystemRepository
    private let cacheRepo: any ScanCacheRepository
    private let cacheKey = "large_files_scan"

    init(fileSystemRepo: any FileSystemRepository, cacheRepo: any ScanCacheRepository) {
        self.fileSystemRepo = fileSystemRepo
        self.cacheRepo = cacheRepo
    }

    struct Output {
        let items: [FileItem]      // відсортовані від більшого до меншого
        let totalSize: Int64
    }

    func execute(
        in directory: URL,
        minimumSizeMB: Int = 50,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> Output {

        let minBytes = Int64(minimumSizeMB) * 1024 * 1024
        var items: [FileItem] = []

        let options = FileEnumerationOptions(
            skipHiddenFiles: false,
            followSymlinks: false,
            maxDepth: nil,
            minimumSize: minBytes,
            olderThan: nil,
            fileKindFilter: nil
        )

        let stream = try await fileSystemRepo.enumerateFiles(at: directory, options: options)
        var count = 0
        for try await item in stream {
            items.append(item)
            count += 1
            if count % 100 == 0 {
                onProgress(min(0.95, Double(count) / 10000.0), item.name)
            }
        }

        items.sort { $0.size > $1.size }
        let total = items.reduce(0) { $0 + $1.size }
        onProgress(1.0, "")

        return Output(items: items, totalSize: total)
    }
}

// MARK: - ScanStartupItemsUseCase
final class ScanStartupItemsUseCase {

    private let startupRepo: any StartupRepository

    init(startupRepo: any StartupRepository) {
        self.startupRepo = startupRepo
    }

    struct Output {
        let allItems: [StartupItem]
        let enabledCount: Int
        let agentCount: Int
        let daemonCount: Int
        let loginItemCount: Int
    }

    func execute() async throws -> Output {
        let items = try await startupRepo.allStartupItems()
        return Output(
            allItems: items,
            enabledCount:    items.filter { $0.isEnabled }.count,
            agentCount:      items.filter { $0.kind == .launchAgent }.count,
            daemonCount:     items.filter { $0.kind == .launchDaemon }.count,
            loginItemCount:  items.filter { $0.kind == .loginItem }.count
        )
    }
}

// MARK: - ScanPrivacyUseCase
final class ScanPrivacyUseCase {

    private let privacyRepo: any PrivacyRepository

    init(privacyRepo: any PrivacyRepository) {
        self.privacyRepo = privacyRepo
    }

    struct PermissionSummary {
        let permission: SystemPermission
        let status: PermissionStatus
        let appsWithAccess: [AppPermissionEntry]
    }

    struct Output {
        let summaries: [PermissionSummary]
        let criticalIssues: [SystemPermission]   // denied критичні дозволи
        let hasFullDiskAccess: Bool
    }

    func execute() async throws -> Output {
        var summaries: [PermissionSummary] = []

        for permission in SystemPermission.allCases {
            let status = await privacyRepo.permissionStatus(for: permission)
            let apps = (try? await privacyRepo.appsWithPermission(permission)) ?? []
            summaries.append(PermissionSummary(
                permission: permission,
                status: status,
                appsWithAccess: apps
            ))
        }

        let criticalIssues = summaries
            .filter { $0.permission.isCritical && $0.status == .denied }
            .map { $0.permission }

        let hasFDA = summaries
            .first { $0.permission == .fullDiskAccess }?.status == .authorized

        return Output(summaries: summaries, criticalIssues: criticalIssues, hasFullDiskAccess: hasFDA)
    }
}

// MARK: - ScanAppsUseCase
final class ScanAppsUseCase {

    private let appRepo: any AppRepository

    init(appRepo: any AppRepository) {
        self.appRepo = appRepo
    }

    struct Output {
        let apps: [AppInfo]
        let totalSizeBytes: Int64
        let largestApps: [AppInfo]       // top 10
        let unusedApps: [AppInfo]        // lastUsed > 180 days ago
    }

    func execute(onProgress: @escaping (Double) -> Void) async throws -> Output {
        onProgress(0.1)
        let apps = try await appRepo.installedApps()
        onProgress(0.9)

        let total = apps.reduce(0) { $0 + $1.sizeBytes }
        let largest = Array(apps.prefix(10))
        let cutoff = Calendar.current.date(byAdding: .day, value: -180, to: Date()) ?? Date()
        let unused = apps.filter {
            if let used = $0.lastUsed { return used < cutoff }
            return false
        }

        onProgress(1.0)
        return Output(
            apps: apps,
            totalSizeBytes: total,
            largestApps: largest,
            unusedApps: unused
        )
    }
}
