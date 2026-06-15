// AppRepository.swift
// Знаходить встановлені додатки через FileManager + NSWorkspace.
// Виявляє залишки видалених додатків в стандартних місцях.

import Foundation
import AppKit

final class DefaultAppRepository: AppRepository, @unchecked Sendable {

    // MARK: - Installed apps
    func installedApps() async throws -> [AppInfo] {
        let searchPaths: [URL] = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications"),
        ]

        var apps: [AppInfo] = []
        let fm = FileManager.default

        for searchPath in searchPaths {
            guard let contents = try? fm.contentsOfDirectory(
                at: searchPath,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                options: .skipsHiddenFiles
            ) else { continue }

            for appURL in contents where appURL.pathExtension == "app" {
                guard let info = makeAppInfo(from: appURL) else { continue }
                apps.append(info)
            }
        }

        // Sort by size descending
        return apps.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    // MARK: - Find leftovers for a bundle ID
    // Перевіряємо всі стандартні місця де додатки залишають файли.
    func findLeftovers(for bundle: String) async throws -> [FileItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var leftovers: [FileItem] = []

        let searchLocations: [(URL, String)] = [
            (home.appendingPathComponent("Library/Application Support"),    bundle),
            (home.appendingPathComponent("Library/Preferences"),            bundle),
            (home.appendingPathComponent("Library/Caches"),                 bundle),
            (home.appendingPathComponent("Library/Logs"),                   bundle),
            (home.appendingPathComponent("Library/Saved Application State"), bundle),
            (home.appendingPathComponent("Library/Containers"),             bundle),
            (home.appendingPathComponent("Library/Group Containers"),       bundle),
            (URL(fileURLWithPath: "/Library/Application Support"),          bundle),
            (URL(fileURLWithPath: "/Library/Preferences"),                  bundle),
        ]

        let fm = FileManager.default
        for (directory, bundleID) in searchLocations {
            guard let contents = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .isDirectoryKey],
                options: .skipsHiddenFiles
            ) else { continue }

            for item in contents {
                let name = item.lastPathComponent
                // Шукаємо за bundle ID або частиною назви
                let bundleParts = bundleID.components(separatedBy: ".")
                let appName = bundleParts.last ?? bundleID

                if name.localizedCaseInsensitiveContains(bundleID)
                    || name.localizedCaseInsensitiveContains(appName) {
                    let resources = try? item.resourceValues(forKeys: [
                        .fileSizeKey, .creationDateKey, .contentModificationDateKey, .isDirectoryKey
                    ])
                    let size = Int64(resources?.fileSize ?? 0)
                    leftovers.append(FileItem(
                        url: item,
                        name: name,
                        size: size,
                        createdAt: resources?.creationDate ?? Date(),
                        modifiedAt: resources?.contentModificationDate ?? Date(),
                        kind: .appSupport
                    ))
                }
            }
        }

        return leftovers
    }

    // MARK: - Uninstall
    func uninstall(app: AppInfo, removeLeftovers: Bool) async throws {
        // 1. Move app bundle to Trash
        var resultURL: NSURL?
        do {
            try FileManager.default.trashItem(at: app.url, resultingItemURL: &resultURL)
        } catch {
            throw AppError.fileDeleteFailed(path: app.url.path, underlying: error)
        }

        // 2. Find and trash leftovers if requested
        if removeLeftovers {
            let leftovers = try await findLeftovers(for: app.bundleIdentifier)
            for item in leftovers {
                try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            }
        }
    }

    // MARK: - Private
    private func makeAppInfo(from url: URL) -> AppInfo? {
        let infoPlistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let plist = NSDictionary(contentsOf: infoPlistURL) else { return nil }

        let bundleID = plist["CFBundleIdentifier"] as? String ?? url.deletingPathExtension().lastPathComponent
        let name     = plist["CFBundleName"] as? String
            ?? plist["CFBundleDisplayName"] as? String
            ?? url.deletingPathExtension().lastPathComponent
        let version  = plist["CFBundleShortVersionString"] as? String
            ?? plist["CFBundleVersion"] as? String
            ?? "?"
        let isSystem = url.path.hasPrefix("/System")

        // Розмір через du — дорого, тому рахуємо приблизно
        let size = approximateSize(of: url)

        return AppInfo(
            id: UUID(),
            name: name,
            bundleIdentifier: bundleID,
            version: version,
            url: url,
            sizeBytes: size,
            lastUsed: nil,
            isSystemApp: isSystem
        )
    }

    private func approximateSize(of url: URL) -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        for case let file as URL in enumerator {
            if let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}
