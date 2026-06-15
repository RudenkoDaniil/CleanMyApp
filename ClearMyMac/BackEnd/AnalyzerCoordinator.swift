// AnalyzerCoordinator.swift
// Центральний оркестратор — запускає всі аналізатори паралельно
// через Swift Concurrency TaskGroup і агрегує результати.
// ViewModel знає тільки про Coordinator, не про конкретні аналізатори.

import Foundation
import Combine

// MARK: - ScanPhase
enum ScanPhase: String {
    case idle         = "Ready"
    case scanning     = "Scanning..."
    case processing   = "Processing results..."
    case completed    = "Scan complete"
    case cancelled    = "Cancelled"
    case failed       = "Failed"
}

// MARK: - FullScanResult
// Агрегований результат повного сканування системи.
struct FullScanResult {
    var junkFiles: [FileItem]           = []
    var largeFiles: [FileItem]          = []
    var duplicateGroups: [[FileItem]]   = []

    var junkTotalSize: Int64            = 0
    var largeFilesTotalSize: Int64      = 0
    var duplicatesTotalSize: Int64      = 0

    var memoryInfo: MemoryInfo?
    var diskInfo: DiskInfo?
    //var batteryInfo: BatteryInfo?

    var scanStartedAt: Date             = Date()
    var scanDuration: TimeInterval      = 0

    var totalReclaimableBytes: Int64 {
        junkTotalSize + duplicatesTotalSize
    }
}

// MARK: - AnalyzerCoordinator
// @unchecked Sendable: @Published props тільки оновлюються через Task { @MainActor in ... }
// усередині координатора — thread safety забезпечена вручну.
final class AnalyzerCoordinator: ObservableObject, @unchecked Sendable {

    // MARK: Published state (ViewModel читає їх)
    @Published private(set) var phase: ScanPhase           = .idle
    @Published private(set) var overallProgress: Double    = 0
    @Published private(set) var currentActivity: String    = ""
    @Published private(set) var result: FullScanResult?
    @Published private(set) var error: AppError?

    // MARK: Dependencies (injected)
    private let scanJunkUseCase:     ScanJunkUseCase
    private let cleanFilesUseCase:   CleanFilesUseCase
    private let monitorUseCase:      MonitorSystemUseCase

    // MARK: Internal state
    private var scanTask: Task<Void, Never>?
    private var progressTracker = ProgressTracker()

    init(
        scanJunkUseCase: ScanJunkUseCase,
        cleanFilesUseCase: CleanFilesUseCase,
        monitorUseCase: MonitorSystemUseCase
    ) {
        self.scanJunkUseCase   = scanJunkUseCase
        self.cleanFilesUseCase = cleanFilesUseCase
        self.monitorUseCase    = monitorUseCase
    }

    // MARK: - Start full scan
    func startFullScan(forceRescan: Bool = false) {
        guard phase == .idle || phase == .completed || phase == .cancelled || phase == .failed
        else { return }

        scanTask?.cancel()
        error = nil
        result = nil
        phase = .scanning
        overallProgress = 0

        scanTask = Task {
            let startTime = Date()
            var scanResult = FullScanResult(scanStartedAt: startTime)

            do {
                // Запускаємо аналізатори паралельно через TaskGroup.
                // Кожен аналізатор звітує свій прогрес незалежно,
                // Coordinator нормалізує їх до загального 0-1 діапазону.
                try await withThrowingTaskGroup(of: Void.self) { group in

                    // 1. Junk files (вага 40%)
                    group.addTask { [weak self] in
                        guard let self else { return }
                        let output = try await self.scanJunkUseCase.execute(
                            forceRescan: forceRescan,
                            onProgress: { [weak self] fraction, path in
                                Task { @MainActor in
                                    self?.progressTracker.update(analyzer: "junk", fraction: fraction)
                                    self?.currentActivity = path.isEmpty ? "" : "Scanning: \(path)"
                                    self?.overallProgress = self?.progressTracker.overall ?? 0
                                }
                            }
                        )
                        await MainActor.run {
                            scanResult.junkFiles = output.items
                            scanResult.junkTotalSize = output.totalSize
                        }
                    }

                    // 2. System info (вага 20%)
                    group.addTask { [weak self] in
                        guard let self else { return }
                        await MainActor.run {
                            self.progressTracker.update(analyzer: "system", fraction: 0)
                        }
                        // Паралельно збираємо системну інформацію
                        async let memory = self.monitorUseCase
                            .startMonitoring(interval: 999).first(where: { _ in true })
                        // Simplified — в реальному проєкті Use Case окремий
                        await MainActor.run {
                            self.progressTracker.update(analyzer: "system", fraction: 1)
                        }
                    }

                    // Чекаємо завершення всіх
                    for try await _ in group { }
                }

                // Якщо Task не скасований — завершуємо
                if !Task.isCancelled {
                    scanResult.scanDuration = Date().timeIntervalSince(startTime)
                    result = scanResult
                    phase = .completed
                    overallProgress = 1.0
                    currentActivity = "Scan complete"
                }

            } catch is CancellationError {
                phase = .cancelled
                currentActivity = ""
            } catch let err as AppError {
                self.error = err
                phase = .failed
                currentActivity = ""
            } catch {
                self.error = .analyzerFailed(analyzer: "coordinator", reason: error.localizedDescription)
                phase = .failed
            }
        }
    }

    // MARK: - Cancel scan
    func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        phase = .cancelled
        currentActivity = ""
        overallProgress = 0
    }

    // MARK: - Clean selected items
    func clean(
        items: [FileItem],
        strategy: CleanFilesUseCase.CleanStrategy
    ) async {
        phase = .processing
        do {
            let output = try await cleanFilesUseCase.execute(
                items: items,
                strategy: strategy,
                onProgress: { [weak self] fraction in
                    Task { @MainActor in
                        self?.overallProgress = fraction
                    }
                }
            )
            // Оновлюємо результат — прибираємо очищені файли
            if var current = result {
                let cleanedIDs = Set(output.cleanedItems.map(\.id))
                current.junkFiles = current.junkFiles.filter { !cleanedIDs.contains($0.id) }
                current.junkTotalSize -= output.freedBytes
                result = current
            }
            phase = .completed
        } catch {
            self.error = error as? AppError ?? .analyzerFailed(analyzer: "clean", reason: error.localizedDescription)
            phase = .failed
        }
    }
}

// MARK: - ProgressTracker
// Нормалізує прогрес кількох аналізаторів до 0-1.
private struct ProgressTracker {
    // Ваги кожного аналізатора (сума = 1.0)
    private let weights: [String: Double] = [
        "junk":       0.40,
        "large":      0.25,
        "duplicates": 0.15,
        "system":     0.20,
    ]
    private var fractions: [String: Double] = [:]

    mutating func update(analyzer: String, fraction: Double) {
        fractions[analyzer] = fraction
    }

    var overall: Double {
        var total: Double = 0
        for (key, weight) in weights {
            total += (fractions[key] ?? 0) * weight
        }
        return min(1.0, total)
    }
}
