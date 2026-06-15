// ModuleScanViewModel+Storage.swift
// Extension до ModuleScanViewModel — додає handling нових Storage модулів.
// В runScan() switch додай ці cases перед case .privacy:

import Foundation

extension ModuleScanViewModel {

    func runStorageScan() async throws -> ScanResultData {
        switch module {

        case .emailAttachments:
            addLog("Scanning Mail attachments...")
            let out = try await EmailAttachmentsUseCase().execute { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f
                    if !path.isEmpty { self?.currentActivity = path }
                }
            }
            addLog("\(out.attachments.count) attachments — \(fmt(out.totalSize))")
            if out.duplicatesSize > 0 {
                addLog("Also in Downloads: \(fmt(out.duplicatesSize))")
            }
            return .emailAttachments(
                attachments: out.attachments,
                totalSize: out.totalSize,
                duplicatesSize: out.duplicatesSize
            )

        case .browserCache:
            addLog("Scanning browser caches...")
            let out = try await BrowserCacheUseCase().execute { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f
                    if !path.isEmpty { self?.currentActivity = path }
                }
            }
            addLog("Total cache: \(fmt(out.totalSize))")
            for (browser, size) in out.byBrowser.sorted(by: { $0.value > $1.value }) {
                addLog("  \(browser): \(fmt(size))")
            }
            return .browserCache(items: out.items, totalSize: out.totalSize, byBrowser: out.byBrowser)

        case .iosBackups:
            addLog("Scanning iOS backups...")
            let out = try await iOSBackupsUseCase().execute { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f
                    if !path.isEmpty { self?.currentActivity = path }
                }
            }
            addLog("\(out.backups.count) backups — \(fmt(out.totalSize))")
            if out.oldBackupsSize > 0 {
                addLog("Old backups (90+ days): \(fmt(out.oldBackupsSize))")
            }
            return .iosBackups(
                backups: out.backups,
                totalSize: out.totalSize,
                oldSize: out.oldBackupsSize
            )

        case .xcodeloat:
            addLog("Scanning Xcode bloat...")
            let out = try await XcodeBloatUseCase().execute { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f
                    if !path.isEmpty { self?.currentActivity = path }
                }
            }
            addLog("Total: \(fmt(out.totalSize))")
            addLog("Safe to delete: \(fmt(out.safeToDeleteSize))")
            return .xcodeBloat(
                items: out.items,
                totalSize: out.totalSize,
                safeSize: out.safeToDeleteSize
            )

        case .timeMachine:
            addLog("Reading Time Machine status...")
            let out = try await TimeMachineUseCase().execute { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f
                    if !path.isEmpty { self?.currentActivity = path }
                }
            }
            addLog("Status: \(out.status)")
            addLog("Last backup: \(out.lastBackupFormatted)")
            addLog("Destinations: \(out.destinations.count)")
            return .timeMachine(output: out)

        default:
            throw AppError.analyzerFailed(analyzer: module.rawValue, reason: "Not a storage module")
        }
    }

    private func fmt(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
}
