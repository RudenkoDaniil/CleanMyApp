// UseCases.swift
// Бізнес-логіка застосунку — між ViewModel і Repository.
// Use Case знає ЩО робити (бізнес-правила),
// Repository знає ЯК це зробити (технічні деталі).
// ViewModel знає ЯК показати результат (UI-логіка).

import Foundation
import Combine

// MARK: - ScanJunkUseCase
final class ScanJunkUseCase {

    private let fileSystemRepo: any FileSystemRepository
    private let cacheRepo: any ScanCacheRepository
    private let cacheKey = "junk_scan"
    private let cacheValiditySeconds: TimeInterval = 3600  // 1 година

    init(
        fileSystemRepo: any FileSystemRepository,
        cacheRepo: any ScanCacheRepository
    ) {
        self.fileSystemRepo = fileSystemRepo
        self.cacheRepo = cacheRepo
    }

    struct Output {
        let items: [FileItem]
        let totalSize: Int64
        let fromCache: Bool
    }

    func execute(
        forceRescan: Bool = false,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> Output {

        // Повертаємо кеш якщо він свіжий і rescan не потрібен
        if !forceRescan,
           let lastScan = cacheRepo.lastScanDate(forKey: cacheKey),
           Date().timeIntervalSince(lastScan) < cacheValiditySeconds,
           let cached = try? cacheRepo.load(forKey: cacheKey, as: [CodableFileItem].self) {
            let items = cached.map(\.fileItem)
            return Output(items: items, totalSize: items.reduce(0) { $0 + $1.size }, fromCache: true)
        }

        // Збираємо файли з усіх junk-шляхів паралельно
        let home = FileManager.default.homeDirectoryForCurrentUser
        let junkPaths: [URL] = [
            home.appendingPathComponent("Library/Caches"),
            home.appendingPathComponent("Library/Logs"),
            home.appendingPathComponent("Library/Saved Application State"),
            home.appendingPathComponent("Library/Developer/Xcode/DerivedData"),
            URL(fileURLWithPath: "/private/tmp"),
            home.appendingPathComponent(".Trash"),
        ]

        var allItems: [FileItem] = []

        for (index, path) in junkPaths.enumerated() {
            let baseFraction = Double(index) / Double(junkPaths.count)
            let stepSize = 1.0 / Double(junkPaths.count)

            let stream = try await fileSystemRepo.enumerateFiles(
                at: path,
                options: .default
            )

            for try await item in stream {
                allItems.append(item)
                onProgress(baseFraction + stepSize * 0.9, item.url.lastPathComponent)
            }
        }

        onProgress(1.0, "")

        // Кешуємо результат
        let codable = allItems.map(CodableFileItem.init)
        try? cacheRepo.save(codable, forKey: cacheKey)

        let total = allItems.reduce(0) { $0 + $1.size }
        return Output(items: allItems, totalSize: total, fromCache: false)
    }
}

// MARK: - CleanFilesUseCase
final class CleanFilesUseCase {

    private let fileSystemRepo: any FileSystemRepository
    private let cacheRepo: any ScanCacheRepository

    init(
        fileSystemRepo: any FileSystemRepository,
        cacheRepo: any ScanCacheRepository
    ) {
        self.fileSystemRepo = fileSystemRepo
        self.cacheRepo = cacheRepo
    }

    enum CleanStrategy {
        case moveToTrash    // безпечно — можна відновити
        case permanent      // назавжди — тільки після підтвердження
    }

    struct Output {
        let cleanedItems: [FileItem]
        let freedBytes: Int64
        let failedItems: [FileItem]
    }

    func execute(
        items: [FileItem],
        strategy: CleanStrategy,
        onProgress: @escaping (Double) -> Void
    ) async throws -> Output {
        var cleaned: [FileItem] = []
        var failed: [FileItem] = []
        var freedBytes: Int64 = 0

        for (index, item) in items.enumerated() {
            onProgress(Double(index) / Double(items.count))
            do {
                switch strategy {
                case .moveToTrash:
                    _ = try await fileSystemRepo.moveToTrash([item.url])
                case .permanent:
                    try await fileSystemRepo.delete([item.url])
                }
                cleaned.append(item)
                freedBytes += item.size
            } catch {
                failed.append(item)
            }
        }

        // Інвалідуємо кеш після очищення
        cacheRepo.invalidate(forKey: "junk_scan")
        onProgress(1.0)

        return Output(cleanedItems: cleaned, freedBytes: freedBytes, failedItems: failed)
    }
}

// MARK: - MonitorSystemUseCase
// Use case для real-time моніторингу (не scan, а потік значень)
final class MonitorSystemUseCase {

    private let systemInfoRepo: any SystemInfoRepository
    private var monitoringTask: Task<Void, Never>?

    init(systemInfoRepo: any SystemInfoRepository) {
        self.systemInfoRepo = systemInfoRepo
    }

    struct SystemSnapshot {
        let memory: MemoryInfo
        let cpu: CPUInfo
        let disk: DiskInfo?
        //let battery: BatteryInfo?
        let timestamp: Date
    }

    // Повертає AsyncStream що оновлюється кожні N секунд
    func startMonitoring(interval: TimeInterval = 2.0) -> AsyncStream<SystemSnapshot> {
        AsyncStream { continuation in
            monitoringTask = Task {
                while !Task.isCancelled {
                    do {
                        let memory  = try await systemInfoRepo.memoryUsage()
                        let cpu     = try await systemInfoRepo.cpuUsage()
                        let disk    = try? await systemInfoRepo.diskInfo(
                            for: URL(fileURLWithPath: "/")
                        )
                        //let battery = try? await systemInfoRepo.batteryInfo()

                        continuation.yield(SystemSnapshot(
                            memory: memory,
                            cpu: cpu,
                            disk: disk,
                            //battery: battery,
                            timestamp: Date()
                        ))
                    } catch {
                        // Не зупиняємо стрім при помилці — просто пропускаємо
                    }

                    try? await Task.sleep(for: .seconds(interval))
                }
                continuation.finish()
            }

            continuation.onTermination = { [weak self] _ in
                self?.monitoringTask?.cancel()
            }
        }
    }

    func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
    }
}

// MARK: - CodableFileItem (для кешування)
// FileItem не Codable (має URL) — тому окрема кодована версія.
struct CodableFileItem: Codable {
    let path: String
    let name: String
    let size: Int64
    let createdAt: Date
    let modifiedAt: Date
    let kindRaw: String

    init(_ item: FileItem) {
        self.path      = item.url.path
        self.name      = item.name
        self.size      = item.size
        self.createdAt = item.createdAt
        self.modifiedAt = item.modifiedAt
        self.kindRaw   = item.kind.rawValue
    }

    var fileItem: FileItem {
        FileItem(
            url: URL(fileURLWithPath: path),
            name: name,
            size: size,
            createdAt: createdAt,
            modifiedAt: modifiedAt,
            kind: FileKind(rawValue: kindRaw) ?? .other
        )
    }
}
