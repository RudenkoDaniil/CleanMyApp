// DIContainer.swift
// Dependency Injection Container — єдина точка збирання всіх залежностей.
// Створюється один раз при запуску застосунку і передається вниз через environment.
// Такий підхід дозволяє замінити будь-яку залежність на mock для тестів
// не змінюючи жодного файлу крім DIContainer або тесту.

import Foundation
import SwiftUI

// MARK: - DIContainer
@MainActor
final class DIContainer: ObservableObject {

    // MARK: Repositories (singleton per container)
    let fileSystemRepo: any FileSystemRepository
    let systemInfoRepo: any SystemInfoRepository
    let scanCacheRepo: any ScanCacheRepository
    let llmRepo: any LLMRepository

    // MARK: Use Cases
    let scanJunkUseCase: ScanJunkUseCase
    let cleanFilesUseCase: CleanFilesUseCase
    let monitorUseCase: MonitorSystemUseCase

    // MARK: Coordinator
    let analyzerCoordinator: AnalyzerCoordinator

    // MARK: - Production init
    init() {
        // Repositories
        let fsRepo    = DefaultFileSystemRepository()
        let sysRepo   = DefaultSystemInfoRepository()
        let cacheRepo = DefaultScanCacheRepository()
        let llm       = OllamaLLMRepository()

        self.fileSystemRepo = fsRepo
        self.systemInfoRepo = sysRepo
        self.scanCacheRepo  = cacheRepo
        self.llmRepo        = llm

        // Use Cases
        let scanJunk = ScanJunkUseCase(
            fileSystemRepo: fsRepo,
            cacheRepo: cacheRepo
        )
        let clean = CleanFilesUseCase(
            fileSystemRepo: fsRepo,
            cacheRepo: cacheRepo
        )
        let monitor = MonitorSystemUseCase(systemInfoRepo: sysRepo)

        self.scanJunkUseCase  = scanJunk
        self.cleanFilesUseCase = clean
        self.monitorUseCase   = monitor

        // Coordinator
        self.analyzerCoordinator = AnalyzerCoordinator(
            scanJunkUseCase: scanJunk,
            cleanFilesUseCase: clean,
            monitorUseCase: monitor
        )
    }

    // MARK: - Test init (mock dependencies)
    init(
        fileSystemRepo: any FileSystemRepository,
        systemInfoRepo: any SystemInfoRepository,
        scanCacheRepo: any ScanCacheRepository,
        llmRepo: any LLMRepository
    ) {
        self.fileSystemRepo = fileSystemRepo
        self.systemInfoRepo = systemInfoRepo
        self.scanCacheRepo  = scanCacheRepo
        self.llmRepo        = llmRepo

        let scanJunk = ScanJunkUseCase(fileSystemRepo: fileSystemRepo, cacheRepo: scanCacheRepo)
        let clean    = CleanFilesUseCase(fileSystemRepo: fileSystemRepo, cacheRepo: scanCacheRepo)
        let monitor  = MonitorSystemUseCase(systemInfoRepo: systemInfoRepo)

        self.scanJunkUseCase   = scanJunk
        self.cleanFilesUseCase = clean
        self.monitorUseCase    = monitor

        self.analyzerCoordinator = AnalyzerCoordinator(
            scanJunkUseCase: scanJunk,
            cleanFilesUseCase: clean,
            monitorUseCase: monitor
        )
    }

    // MARK: - ViewModel factories
    // ViewModels створюються свіжими кожного разу (не сінглтони)
    // бо вони прив'язані до конкретного View-lifecycle.

    func makeDashboardViewModel() -> DashboardViewModel {
        DashboardViewModel(
            coordinator: analyzerCoordinator,
            monitorUseCase: monitorUseCase
        )
    }

    func makeScannerViewModel() -> ScannerViewModel {
        ScannerViewModel(coordinator: analyzerCoordinator)
    }

    func makeAssistantViewModel() -> AssistantViewModel {
        AssistantViewModel(
            llmRepo: llmRepo,
            coordinator: analyzerCoordinator
        )
    }
}

// MARK: - Environment Key
@MainActor
private struct DIContainerKey: @MainActor EnvironmentKey {
    static let defaultValue = DIContainer()
}

extension EnvironmentValues {
    var diContainer: DIContainer {
        get { self[DIContainerKey.self] }
        set { self[DIContainerKey.self] = newValue }
    }
}

// MARK: - Convenience View extension
extension View {
    func withDIContainer(_ container: DIContainer) -> some View {
        self.environment(\.diContainer, container)
            .environmentObject(container)
    }
}
