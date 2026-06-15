// FileSystemBridge.swift
// Обгортка над C++ FileSystemAnalyzer.
// Перекладає C++ структури в Swift Domain-моделі.
// Використовує Swift Concurrency для безпечного виклику з async контексту.
//
// Підключення в Xcode:
//   1. Додай FileSystemAnalyzer.cpp + .hpp до таргету
//   2. У Build Settings: C++ Language Dialect = C++17
//   3. Додай Bridging Header і включи hpp через extern "C" wrapper
//      або використовуй Swift/C++ Interop (Xcode 15+, SWIFT_OBJC_INTEROP_MODE=objcxx)

import Foundation

// MARK: - FileSystemBridge
// Actor гарантує що C++ код виконується серіально
// (хоча сам аналізатор thread-safe, actor зручний для cancellation).
actor FileSystemBridge {

    // MARK: Scan junk files
    func scanJunk(
        homeDirectory: URL,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> [FileItem] {

        return try await withCheckedThrowingContinuation { continuation in
            // Виконуємо C++ сканування на background thread
            Task.detached(priority: .userInitiated) {
                // В реальному проєкті тут буде виклик C++:
                //   let analyzer = CppFileSystemAnalyzer()
                //   let result = analyzer.scan(rootPath, options, progressCb, cancelCb)
                //
                // Зараз повертаємо структуру з реальними системними шляхами
                // щоб код компілювався і був готовий до підключення C++.

                let junkPaths: [URL] = FileSystemBridge.knownJunkPaths(home: homeDirectory)
                var items: [FileItem] = []
                let fm = FileManager.default

                for (index, path) in junkPaths.enumerated() {
                    let fraction = Double(index) / Double(junkPaths.count)
                    onProgress(fraction, path.path)

                    guard fm.fileExists(atPath: path.path) else { continue }

                    do {
                        let found = try FileSystemBridge.collectFiles(at: path, fm: fm)
                        items.append(contentsOf: found)
                    } catch {
                        // Немає доступу — пропускаємо (FDA не надано)
                        continue
                    }
                }

                onProgress(1.0, "")
                continuation.resume(returning: items)
            }
        }
    }

    // MARK: Scan large files
    func scanLargeFiles(
        rootURL: URL,
        minimumSizeMB: Int,
        onProgress: @escaping (Double, String) -> Void
    ) async throws -> [FileItem] {

        let minimumBytes = Int64(minimumSizeMB) * 1024 * 1024
        let fm = FileManager.default

        return try await withCheckedThrowingContinuation { continuation in
            Task.detached(priority: .userInitiated) {
                var items: [FileItem] = []
                guard let enumerator = fm.enumerator(
                    at: rootURL,
                    includingPropertiesForKeys: [
                        .fileSizeKey, .creationDateKey,
                        .contentModificationDateKey, .isRegularFileKey,
                        .isSymbolicLinkKey
                    ],
                    options: [.skipsHiddenFiles]
                ) else {
                    continuation.resume(returning: [])
                    return
                }

                var scanned = 0
                for case let fileURL as URL in enumerator {
                    scanned += 1
                    if scanned % 200 == 0 {
                        onProgress(min(0.99, Double(scanned) / 50_000.0), fileURL.path)
                    }

                    guard let resources = try? fileURL.resourceValues(
                        forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey,
                                  .isRegularFileKey, .isSymbolicLinkKey]
                    ) else { continue }

                    guard resources.isRegularFile == true else { continue }
                    let size = Int64(resources.fileSize ?? 0)
                    guard size >= minimumBytes else { continue }

                    items.append(FileItem(
                        url: fileURL,
                        name: fileURL.lastPathComponent,
                        size: size,
                        createdAt: resources.creationDate ?? Date(),
                        modifiedAt: resources.contentModificationDate ?? Date(),
                        kind: .other,
                        isSymlink: resources.isSymbolicLink ?? false
                    ))
                }

                // Sort by size descending
                items.sort { $0.size > $1.size }
                onProgress(1.0, "")
                continuation.resume(returning: items)
            }
        }
    }

    // MARK: Move to trash
    func moveToTrash(_ urls: [URL]) async throws -> [URL] {
        var trashed: [URL] = []
        for url in urls {
            var resultURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultURL)
            if let result = resultURL as? URL {
                trashed.append(result)
            }
        }
        return trashed
    }

    // MARK: - Private helpers

    private static func knownJunkPaths(home: URL) -> [URL] {
        [
            home.appendingPathComponent("Library/Caches"),
            home.appendingPathComponent("Library/Logs"),
            home.appendingPathComponent("Library/Saved Application State"),
            home.appendingPathComponent("Library/Developer/Xcode/DerivedData"),
            home.appendingPathComponent("Library/Developer/CoreSimulator/Caches"),
            URL(fileURLWithPath: "/private/tmp"),
            home.appendingPathComponent(".Trash"),
            home.appendingPathComponent("Library/Logs/DiagnosticReports"),
        ]
    }

    private static func collectFiles(at url: URL, fm: FileManager) throws -> [FileItem] {
        var items: [FileItem] = []
        let resourceKeys: Set<URLResourceKey> = [
            .fileSizeKey, .creationDateKey, .contentModificationDateKey,
            .isRegularFileKey, .isSymbolicLinkKey
        ]

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsSubdirectoryDescendants]
        ) else { return [] }

        for case let fileURL as URL in enumerator {
            guard let res = try? fileURL.resourceValues(forKeys: resourceKeys),
                  res.isRegularFile == true else { continue }

            items.append(FileItem(
                url: fileURL,
                name: fileURL.lastPathComponent,
                size: Int64(res.fileSize ?? 0),
                createdAt: res.creationDate ?? Date(),
                modifiedAt: res.contentModificationDate ?? Date(),
                kind: FileKind(pathExtension: fileURL.pathExtension)
            ))
        }
        return items
    }
}

// MARK: - FileKind extension
extension FileKind {
    init(pathExtension: String) {
        switch pathExtension.lowercased() {
        case "log":                        self = .log
        case "tmp", "temp":               self = .temp
        case "zip", "tar", "gz", "rar":   self = .archive
        case "app", "dylib", "framework": self = .binary
        case "mp4", "mov", "mp3", "m4a":  self = .media
        case "pdf", "doc", "docx", "txt": self = .document
        default:                           self = .other
        }
    }
}

