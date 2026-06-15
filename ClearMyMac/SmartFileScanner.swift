// SmartFileScanner.swift
// Комбінований підхід: NSMetadataQuery (Spotlight) + FileManager рекурсивний обхід.
// FileManager обхід — той самий механізм що macOS Storage Manager використовує.
// Разом вони покривають ВСЕ: iCloud Drive, GarageBand, Photos Library, зовнішні диски.

import Foundation

// MARK: - Models

struct RichFileItem: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let size: Int64
    let kind: RichFileKind
    let category: FileCategory
    let isBundle: Bool
    let isSafeToDelete: Bool
    let description: String
    let createdAt: Date
    let modifiedAt: Date
    var sizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

enum RichFileKind: String, Sendable, CaseIterable {
    case video          = "Video"
    case photo          = "Photo"
    case rawPhoto       = "RAW Photo"
    case photoLib       = "Photos Library"
    case audio          = "Audio"
    case garageband     = "GarageBand Project"
    case logicPro       = "Logic Pro Project"
    case finalCut       = "Final Cut Project"
    case iMovie         = "iMovie Project"
    case document       = "Document"
    case archive        = "Archive"
    case diskImage      = "Disk Image"
    case virtualMachine = "Virtual Machine"
    case iosApp         = "iOS App"
    case cache          = "Cache"
    case trash          = "Trash"
    case other          = "Other"

    var icon: String {
        switch self {
        case .video, .finalCut, .iMovie:           return "film"
        case .photo, .rawPhoto, .photoLib:         return "photo"
        case .audio, .garageband, .logicPro:       return "music.note"
        case .document:                            return "doc.text"
        case .archive:                             return "doc.zipper"
        case .diskImage:                           return "opticaldiscdrive"
        case .virtualMachine:                      return "desktopcomputer"
        case .iosApp:                              return "iphone"
        case .cache:                               return "square.stack.3d.down.right"
        case .trash:                               return "trash"
        case .other:                               return "doc"
        }
    }
}

enum FileCategory: String, Sendable, CaseIterable {
    case media     = "Media"
    case developer = "Developer"
    case documents = "Documents"
    case system    = "System & Cache"
    case trash     = "Trash"
    case other     = "Other"
}

struct SmartScanOutput: Sendable {
    let largeFiles: [RichFileItem]
    let developerItems: [DeveloperDataItem]
    let trashItems: [RichFileItem]
    let totalLargeSize: Int64
    let totalDeveloperSize: Int64
    let totalTrashSize: Int64
    var totalReclaimable: Int64 { totalDeveloperSize + totalTrashSize }
}

struct DeveloperDataItem: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let name: String
    let size: Int64
    let kind: DeveloperDataKind
    let isSafeToDelete: Bool
    let explanation: String
    var sizeFormatted: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

enum DeveloperDataKind: String, Sendable {
    case derivedData        = "Xcode Derived Data"
    case simulatorRuntime   = "iOS Simulator Runtime"
    case simulatorDevices   = "Simulator Devices"
    case xcodeArchives      = "Xcode Archives"
    case xcodeCache         = "Xcode Cache"
    case xcodeDeviceSupport = "Xcode Device Support"
    case docsets            = "Developer Documentation"
    case npmCache           = "npm Cache"
    case yarnCache          = "Yarn Cache"
    case pipCache           = "pip Cache"
    case brewCache          = "Homebrew Cache"
    case cocoapodsCache     = "CocoaPods Cache"
    case swiftPM            = "Swift Package Manager"

    var icon: String {
        switch self {
        case .derivedData, .xcodeArchives, .xcodeCache,
             .xcodeDeviceSupport, .docsets: return "hammer"
        case .simulatorRuntime, .simulatorDevices: return "iphone"
        case .npmCache, .yarnCache, .pipCache, .swiftPM: return "shippingbox"
        case .brewCache: return "cup.and.saucer"
        case .cocoapodsCache: return "building.columns"
        }
    }
}

// MARK: - SmartFileScanner

final class SmartFileScanner: @unchecked Sendable {

    private let fm = FileManager.default

    // Директорії які ПОВНІСТЮ пропускаємо під час обходу (не заходимо всередину)
    // Ці шляхи або системні, або вже покриті іншими сканерами (DeveloperData, Trash)
    private static let skipPrefixes: [String] = [
        "/System/",
        "/private/var/",
        "/usr/",
        "/bin/",
        "/sbin/",
        "/cores/",
        "/.Trash/",               // покрито scanTrash
        "/.Trashes/",             // покрито scanTrash
        "/Library/Developer/Xcode/DerivedData",  // покрито scanDeveloperData
        "/Library/Developer/CoreSimulator",      // покрито scanDeveloperData
        "/node_modules/",
        "/.git/",
        "/proc/",
        "/dev/",
    ]

    // Бандли — заходимо як у єдиний файл (не рекурсуємо всередину, рахуємо du розмір)
    private static let bundleExtensions: Set<String> = [
        "band", "logicx", "fcpbundle", "fcpx", "imovielibrary",
        "photoslibrary", "vmwarevm", "vbox", "utm", "parallels",
        "xcarchive", "xcodeproj", "xcworkspace"
    ]

    static func realHomeDirectory() -> URL {
        let path = NSHomeDirectory()
        let parts = path.components(separatedBy: "/")
        if let idx = parts.firstIndex(of: "Users"), idx + 1 < parts.count {
            return URL(fileURLWithPath: "/Users/\(parts[idx + 1])")
        }
        return URL(fileURLWithPath: path)
    }

    // MARK: - Main scan
    func scan(
        minimumSizeMB: Int = 50,
        onProgress: @escaping (Double, String) -> Void
    ) async -> SmartScanOutput {
        let home = SmartFileScanner.realHomeDirectory() 
        let docs = home.appendingPathComponent("Documents")

        // Перевіряємо через низькорівневий POSIX — обходить Swift/ObjC обгортки
        let dir = opendir(docs.path)
        onProgress(0.02,"📁 POSIX opendir: \(dir != nil ? "OK" : String(cString: strerror(errno)))")
        if dir != nil { closedir(dir) }

        // Перевіряємо конкретний файл який точно існує
        let testPath = "/Users/daniil/Documents"
        onProgress(0.02,"📁 access() R_OK: \(access(testPath, R_OK) == 0 ? "OK" : String(cString: strerror(errno)))")

        // Який юзер ми є
        onProgress(0.02,"👤 uid: \(getuid()), euid: \(geteuid())")
        onProgress(0.02,"👤 user: \(ProcessInfo.processInfo.environment["USER"] ?? "nil")")

        // Entitlements які реально застосовались
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        task.arguments = ["-d", "--entitlements", "-", ProcessInfo.processInfo.arguments[0]]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        try? task.run()
        task.waitUntilExit()
        onProgress(0.02,"📋 Entitlements: \(String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "nil")")
        
        let minBytes = Int64(minimumSizeMB) * 1024 * 1024

        onProgress(0.02, "Home: \(home.path)")

        onProgress(0.05, "Scanning Trash...")
        let trashItems = scanTrash(home: home)
        onProgress(0.10, "Trash: \(trashItems.count) items — \(fmt(trashItems.reduce(0){$0+$1.size}))")

        onProgress(0.12, "Scanning developer data...")
        let devItems = scanDeveloperData(home: home)
        onProgress(0.20, "Developer: \(devItems.count) items — \(fmt(devItems.reduce(0){$0+$1.size}))")

        // Паралельно запускаємо Spotlight і FileManager обхід
        onProgress(0.22, "Scanning all files (Spotlight + filesystem walk)...")

        async let spotlightFiles = scanViaNSMetadataQuery(home: home, minBytes: minBytes, onProgress: { p, msg in
            onProgress(0.22 + p * 0.35, "[Spotlight] \(msg)")
        })
        async let walkerFiles = scanViaFileManagerWalk(home: home, minBytes: minBytes, onProgress: { p, msg in
            onProgress(0.22 + p * 0.35, "[Walk] \(msg)")
        })

        // Merge результатів — дедуплікація за path
        var (sl, wl) = await (spotlightFiles, walkerFiles)
        var seen = Set<String>(sl.map { $0.url.path })
        for item in wl where !seen.contains(item.url.path) {
            seen.insert(item.url.path)
            sl.append(item)
        }
        let largeFiles = sl.sorted { $0.size > $1.size }

        onProgress(0.99, "Found: \(largeFiles.count) files — \(fmt(largeFiles.reduce(0){$0+$1.size}))")
        onProgress(1.0, "")

        return SmartScanOutput(
            largeFiles: largeFiles,
            developerItems: devItems,
            trashItems: trashItems,
            totalLargeSize: largeFiles.reduce(0) { $0 + $1.size },
            totalDeveloperSize: devItems.reduce(0) { $0 + $1.size },
            totalTrashSize: trashItems.reduce(0) { $0 + $1.size }
        )
    }

    // MARK: - FileManager recursive walk (головний новий метод)
    // Це те що робить macOS Storage Manager — обходить ВСІ гілки файлової системи.
    // Для бандлів (`.band`, `.photoslibrary` тощо) не заходить всередину — рахує du.
    func scanViaFileManagerWalk(
        home: URL,
        minBytes: Int64,
        onProgress: @escaping (Double, String) -> Void
    ) async -> [RichFileItem] {
        return await Task.detached(priority: .userInitiated) {
            var results: [RichFileItem] = []
            var count = 0

            // Кореневі директорії для обходу:
            // home — Documents, Downloads, Desktop, Movies, Music, Pictures
            // /Volumes — зовнішні диски
            var roots: [URL] = [home]
            if let vols = try? self.fm.contentsOfDirectory(
                at: URL(fileURLWithPath: "/Volumes"),
                includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
            ) {
                roots.append(contentsOf: vols)
            }

            for root in roots {
                self.walkDirectory(
                    root,
                    minBytes: minBytes,
                    results: &results,
                    count: &count,
                    onProgress: onProgress
                )
            }

            return results.sorted { $0.size > $1.size }
        }.value
    }

    /// Рекурсивний обхід директорії.
    /// - Бандли: не заходить всередину, рахує розмір через `du`.
    /// - Системні / dev шляхи: пропускає повністю.
    private func walkDirectory(
        _ dir: URL,
        minBytes: Int64,
        results: inout [RichFileItem],
        count: inout Int,
        onProgress: @escaping (Double, String) -> Void
    ) {
        guard let enumerator = fm.enumerator(
            at: dir,
            includingPropertiesForKeys: [
                .fileSizeKey,
                .isDirectoryKey,
                .isSymbolicLinkKey,
                .creationDateKey,
                .contentModificationDateKey,
                .isPackageKey,
            ],
            options: [.skipsSubdirectoryDescendants]  // ← ми самі контролюємо рекурсію
        ) else { return }

        for case let item as URL in enumerator {
            let path = item.path
            let ext  = item.pathExtension.lowercased()

            // Перевіряємо чи треба пропустити цей шлях
            if SmartFileScanner.shouldSkip(path) { continue }

            guard let res = try? item.resourceValues(forKeys: [
                .fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey,
                .creationDateKey, .contentModificationDateKey, .isPackageKey
            ]) else { continue }

            // Символьні посилання пропускаємо — уникаємо циклів
            if res.isSymbolicLink == true { continue }

            let isDir = res.isDirectory ?? false
            let isBundle = SmartFileScanner.bundleExtensions.contains(ext) || (res.isPackage == true && ext != "app")

            if isDir && !isBundle {
                // Звичайна директорія — рекурсуємо
                walkDirectory(item, minBytes: minBytes, results: &results, count: &count, onProgress: onProgress)
                continue
            }

            // Файл або бандл — рахуємо розмір
            let size: Int64
            if isBundle {
                // du для бандлів (.band, .photoslibrary тощо) — точний розмір
                size = duSize(path)
            } else {
                size = Int64(res.fileSize ?? 0)
            }

            guard size >= minBytes else { continue }

            count += 1
            if count % 100 == 0 {
                onProgress(min(0.95, Double(count) / 5000.0), "Walked \(count) items...")
            }

            results.append(makeItem(url: item, size: size, isBundle: isBundle))
        }
    }

    // MARK: - NSMetadataQuery scan (Spotlight — залишаємо як додатковий шар для iCloud)
    private func scanViaNSMetadataQuery(
        home: URL,
        minBytes: Int64,
        onProgress: @escaping (Double, String) -> Void
    ) async -> [RichFileItem] {
        return await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                let query = NSMetadataQuery()

                query.predicate = NSPredicate(
                    format: "kMDItemFSSize >= %lld AND kMDItemFSSize != 0",
                    minBytes
                )

                // iCloud scopes — FileManager walk їх не покриває повністю
                query.searchScopes = [
                    home.path,
                    NSMetadataQueryUbiquitousDocumentsScope,
                    NSMetadataQueryUbiquitousDataScope,
                    NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope,
                ]

                query.sortDescriptors = [
                    NSSortDescriptor(key: "kMDItemFSSize", ascending: false)
                ]

                var observer: NSObjectProtocol?

                observer = NotificationCenter.default.addObserver(
                    forName: .NSMetadataQueryDidFinishGathering,
                    object: query,
                    queue: .main
                ) { [weak query] _ in
                    query?.stop()
                    if let obs = observer {
                        NotificationCenter.default.removeObserver(obs)
                    }

                    guard let q = query else {
                        continuation.resume(returning: [])
                        return
                    }

                    onProgress(0.85, "Processing \(q.resultCount) Spotlight results...")

                    var results: [RichFileItem] = []
                    var seen = Set<String>()

                    q.enumerateResults { item, _, _ in
                        guard let mdItem = item as? NSMetadataItem,
                              let path = mdItem.value(forAttribute: NSMetadataItemPathKey) as? String,
                              !seen.contains(path)
                        else { return }
                        seen.insert(path)

                        if SmartFileScanner.shouldSkip(path) { return }

                        var size = (mdItem.value(forAttribute: NSMetadataItemFSSizeKey) as? Int64) ?? 0

                        let url = URL(fileURLWithPath: path)
                        var isDir: ObjCBool = false
                        self.fm.fileExists(atPath: path, isDirectory: &isDir)
                        let ext = url.pathExtension.lowercased()
                        let isBundle = SmartFileScanner.bundleExtensions.contains(ext)

                        // Spotlight для бандлів часто повертає 0 — рахуємо через du
                        if (isDir.boolValue || isBundle) && size < minBytes {
                            size = self.duSize(path)
                        }

                        guard size >= minBytes else { return }
                        results.append(self.makeItem(url: url, size: size, isBundle: isDir.boolValue || isBundle))
                    }

                    continuation.resume(returning: results.sorted { $0.size > $1.size })
                }

                NotificationCenter.default.addObserver(
                    forName: .NSMetadataQueryGatheringProgress,
                    object: query,
                    queue: .main
                ) { _ in
                    let count = query.resultCount
                    onProgress(0.22 + min(0.60, Double(count) / 10000.0),
                               "Found \(count) items so far...")
                }

                query.start()

                DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                    if query.isStarted { query.stop() }
                }
            }
        }
    }

    // MARK: - Exclude helper (статичний — використовується в обох сканерах)
    static func shouldSkip(_ path: String) -> Bool {
        skipPrefixes.contains { path.contains($0) }
    }

    // Залишаємо старий метод для сумісності
    private func shouldExclude(_ path: String) -> Bool {
        SmartFileScanner.shouldSkip(path)
    }

    // MARK: - du
    func duSize(_ path: String) -> Int64 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        p.arguments = ["-sk", "--", path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError  = Pipe()
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
            if p.isRunning { p.terminate() }
        }
        guard (try? p.run()) != nil else { return 0 }
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard let first = out.components(separatedBy: "\t").first,
              let kb = Int64(first.trimmingCharacters(in: .whitespacesAndNewlines)), kb > 0
        else { return 0 }
        return kb * 1024
    }

    // MARK: - Developer Data
    private func scanDeveloperData(home: URL) -> [DeveloperDataItem] {
        let entries: [(String, DeveloperDataKind, Bool, String)] = [
            ("Library/Developer/Xcode/DerivedData", .derivedData, true,
             "Xcode build cache. Rebuilt on next build. Safe to delete."),
            ("Library/Developer/CoreSimulator/Caches", .simulatorRuntime, true,
             "iOS Simulator runtime caches. Regenerated when you run a simulator."),
            ("Library/Developer/CoreSimulator/Devices", .simulatorDevices, false,
             "Simulator virtual devices with installed apps."),
            ("Library/Developer/Xcode/Archives", .xcodeArchives, false,
             "Xcode app archives. Delete only old versions."),
            ("Library/Developer/Xcode/iOS DeviceSupport", .xcodeDeviceSupport, true,
             "Debug symbols for iOS devices. Re-downloaded when device connects."),
            ("Library/Developer/Xcode/watchOS DeviceSupport", .xcodeDeviceSupport, true,
             "Debug symbols for Apple Watch. Safe to delete."),
            ("Library/Developer/Xcode/visionOS DeviceSupport", .xcodeDeviceSupport, true,
             "Debug symbols for Apple Vision Pro. Safe to delete."),
            ("Library/Caches/com.apple.dt.Xcode", .xcodeCache, true,
             "Xcode interface and module cache. Safe to delete."),
            ("Library/Developer/Xcode/DocumentationCache", .docsets, true,
             "Cached developer docs. Re-downloaded automatically."),
            (".npm/_cacache", .npmCache, true, "npm package cache."),
            (".yarn/cache", .yarnCache, true, "Yarn package cache."),
            ("Library/Caches/pip", .pipCache, true, "Python pip cache."),
            ("Library/Caches/Homebrew", .brewCache, true, "Homebrew packages. Run `brew cleanup`."),
            ("Library/Caches/CocoaPods", .cocoapodsCache, true, "CocoaPods source cache."),
            ("Library/Caches/org.swift.swiftpm", .swiftPM, true, "Swift Package Manager cache."),
        ]
        var items: [DeveloperDataItem] = []
        for (rel, kind, safe, explanation) in entries {
            let url = home.appendingPathComponent(rel)
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = duSize(url.path)
            guard size > 1024 else { continue }
            items.append(DeveloperDataItem(url: url, name: url.lastPathComponent,
                                           size: size, kind: kind,
                                           isSafeToDelete: safe, explanation: explanation))
        }
        return items.sorted { $0.isSafeToDelete && !$1.isSafeToDelete || $0.size > $1.size }
    }

    // MARK: - Trash
    func scanTrash(home: URL) -> [RichFileItem] {
        var items: [RichFileItem] = []
        var paths = [home.appendingPathComponent(".Trash")]
        if let vols = try? fm.contentsOfDirectory(
            at: URL(fileURLWithPath: "/Volumes"),
            includingPropertiesForKeys: nil, options: []) {
            for vol in vols {
                paths.append(vol.appendingPathComponent(".Trashes/\(getuid())"))
            }
        }
        for trashURL in paths {
            guard fm.fileExists(atPath: trashURL.path),
                  let contents = try? fm.contentsOfDirectory(
                    at: trashURL,
                    includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey,
                                                  .creationDateKey, .contentModificationDateKey],
                    options: []) else { continue }
            for item in contents {
                var isDir: ObjCBool = false
                fm.fileExists(atPath: item.path, isDirectory: &isDir)
                let size = isDir.boolValue ? duSize(item.path) :
                    Int64((try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
                let res = try? item.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                items.append(RichFileItem(id: UUID(), url: item, name: item.lastPathComponent,
                    size: size, kind: .trash, category: .trash, isBundle: isDir.boolValue,
                    isSafeToDelete: true,
                    description: "In Trash — permanently delete to reclaim disk space.",
                    createdAt: res?.creationDate ?? Date(),
                    modifiedAt: res?.contentModificationDate ?? Date()))
            }
        }
        return items.sorted { $0.size > $1.size }
    }

    // MARK: - Helpers
    private func makeItem(url: URL, size: Int64, isBundle: Bool) -> RichFileItem {
        let ext  = url.pathExtension.lowercased()
        let path = url.path
        let kind = detectKind(ext: ext, path: path)
        let res  = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        return RichFileItem(id: UUID(), url: url, name: url.lastPathComponent,
            size: size, kind: kind, category: detectCategory(kind),
            isBundle: isBundle,
            isSafeToDelete: kind == .diskImage || kind == .cache,
            description: makeDescription(kind: kind),
            createdAt: res?.creationDate ?? Date(),
            modifiedAt: res?.contentModificationDate ?? Date())
    }

    private func detectKind(ext: String, path: String) -> RichFileKind {
        switch ext {
        case "band":                                   return .garageband
        case "logicx":                                 return .logicPro
        case "fcpbundle", "fcpx":                      return .finalCut
        case "imovielibrary":                          return .iMovie
        case "photoslibrary":                          return .photoLib
        case "mp4","mov","m4v","mkv","avi","wmv","webm","hevc","m2ts": return .video
        case "jpg","jpeg","heic","png","gif","tiff","webp": return .photo
        case "raw","arw","cr2","cr3","nef","orf","rw2","dng","raf": return .rawPhoto
        case "mp3","flac","aac","wav","aiff","m4a","ogg": return .audio
        case "pdf","doc","docx","xls","xlsx","ppt","pptx",
             "pages","numbers","keynote":              return .document
        case "zip","gz","tar","bz2","7z","rar","xz":  return .archive
        case "dmg","iso","img","sparseimage","sparsebundle": return .diskImage
        case "vmwarevm","vbox","utm","parallels":      return .virtualMachine
        case "ipa":                                    return .iosApp
        default:
            if path.contains("GarageBand")             { return .garageband }
            if path.contains("Logic Pro")              { return .logicPro }
            if path.contains("Final Cut")              { return .finalCut }
            return .other
        }
    }

    private func detectCategory(_ kind: RichFileKind) -> FileCategory {
        switch kind {
        case .video, .photo, .rawPhoto, .photoLib,
             .audio, .garageband, .logicPro, .finalCut, .iMovie: return .media
        case .cache:                                               return .system
        case .trash:                                               return .trash
        default:                                                   return .documents
        }
    }

    private func makeDescription(kind: RichFileKind) -> String {
        switch kind {
        case .video:           return "Video file"
        case .photo:           return "Photo"
        case .rawPhoto:        return "RAW photo — original camera file, cannot be recreated"
        case .photoLib:        return "Photos Library — contains all your photos and videos"
        case .audio:           return "Audio file"
        case .garageband:      return "GarageBand project"
        case .logicPro:        return "Logic Pro project"
        case .finalCut:        return "Final Cut Pro project"
        case .iMovie:          return "iMovie library"
        case .archive:         return "Archive — extract contents before deleting"
        case .diskImage:       return "Disk image — safe to delete after installation"
        case .virtualMachine:  return "Virtual machine — delete only if no longer needed"
        case .iosApp:          return "iOS app archive (IPA)"
        default:               return "Large file"
        }
    }

    private func fmt(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
