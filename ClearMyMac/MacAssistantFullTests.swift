// MacAssistantFullTests.swift
// Повний термінальний тест-раннер для всього backend MacAssistant.
// Запуск: swift Tests/MacAssistantFullTests.swift
//
// Покриває:
//   Domain:      AppError, SystemPermission, DomainModels, FileEnumerationOptions
//   Data:        FileSystemRepository, SystemInfoRepository, ScanCacheRepository
//                AppRepository, StartupRepository, PrivacyRepository
//                OllamaLLMRepository (mock), NetworkMonitor
//   UseCases:    ScanJunk, ScanLargeFiles, ScanDuplicates, ScanStartupItems
//                ScanPrivacy, ScanApps, MonitorSystem, CleanFiles
//   Security:    SecurityChecker, PermissionManager
//   Coordinator: AnalyzerCoordinator (phase transitions, progress, cancel)
//   ViewModel:   ScannerViewModel bindings (Combine)

import Foundation

// ════════════════════════════════════════════════════════════
// MARK: - Mini test framework
// ════════════════════════════════════════════════════════════
