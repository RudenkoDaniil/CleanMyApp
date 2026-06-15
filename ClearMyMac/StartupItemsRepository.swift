// StartupItemsRepository.swift
// Читає всі Startup Items: LoginItems (SMAppService), LaunchAgents, LaunchDaemons.
// Для зміни стану своїх агентів — SMAppService API.
// Для читання чужих — парсинг plist-файлів через PropertyListSerialization.

import Foundation
import ServiceManagement

final class DefaultStartupRepository: StartupRepository, @unchecked Sendable {

    // MARK: - All startup items
    func allStartupItems() async throws -> [StartupItem] {
        var items: [StartupItem] = []

        // 1. LaunchAgents user
        let userAgents = readPlistItems(
            from: FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/LaunchAgents"),
            kind: .launchAgent
        )
        items.append(contentsOf: userAgents)

        // 2. LaunchAgents system
        let systemAgents = readPlistItems(
            from: URL(fileURLWithPath: "/Library/LaunchAgents"),
            kind: .launchAgent
        )
        items.append(contentsOf: systemAgents)

        // 3. LaunchDaemons (root — read-only)
        let daemons = readPlistItems(
            from: URL(fileURLWithPath: "/Library/LaunchDaemons"),
            kind: .launchDaemon
        )
        items.append(contentsOf: daemons)

        return items
    }

    // MARK: - Enable / disable via SMAppService (тільки для своїх агентів)
    func setEnabled(_ item: StartupItem, enabled: Bool) async throws {
        guard item.kind == .launchAgent,
              let plistURL = item.plistURL else {
            throw AppError.analyzerFailed(
                analyzer: "StartupRepository",
                reason: "Can only manage own LaunchAgent plists via SMAppService"
            )
        }
        let service = SMAppService.agent(plistName: plistURL.lastPathComponent)
        if enabled {
            try service.register()
        } else {
            try await service.unregister()
        }
    }

    // MARK: - Remove plist file
    func removeAgent(_ item: StartupItem) async throws {
        guard let plistURL = item.plistURL else {
            throw AppError.fileNotFound(path: "unknown")
        }
        do {
            try FileManager.default.removeItem(at: plistURL)
        } catch {
            throw AppError.fileDeleteFailed(path: plistURL.path, underlying: error)
        }
    }

    // MARK: - Private: parse plist directory
    private func readPlistItems(from directory: URL, kind: StartupKind) -> [StartupItem] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: .skipsHiddenFiles
        ) else { return [] }

        return files
            .filter { $0.pathExtension == "plist" }
            .compactMap { plistURL -> StartupItem? in
                guard let dict = NSDictionary(contentsOf: plistURL) else { return nil }
                let label = dict["Label"] as? String ?? plistURL.deletingPathExtension().lastPathComponent
                let program = (dict["Program"] as? String)
                    ?? (dict["ProgramArguments"] as? [String])?.first
                let runAtLoad = dict["RunAtLoad"] as? Bool ?? false
                let disabled  = dict["Disabled"] as? Bool ?? false

                return StartupItem(
                    id: UUID(),
                    label: label,
                    displayName: label.components(separatedBy: ".").last ?? label,
                    executablePath: program,
                    kind: kind,
                    isEnabled: runAtLoad && !disabled,
                    plistURL: plistURL,
                    associatedBundleID: label
                )
            }
    }
}

// MARK: - SMAppService status helper
extension DefaultStartupRepository {
    func ownAgentStatus(plistName: String) -> SMAppService.Status {
        SMAppService.agent(plistName: plistName).status
    }

    func statusDescription(_ status: SMAppService.Status) -> String {
        switch status {
        case .notRegistered:    return "Not registered"
        case .enabled:          return "Enabled"
        case .requiresApproval: return "Waiting for user approval"
        case .notFound:         return "Plist not found in bundle"
        @unknown default:       return "Unknown"
        }
    }
}
