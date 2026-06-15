import Cocoa

class AppDelegate: NSObject, NSApplicationDelegate {
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        
        Task {
            await runTests()
            
            // quit app after tests
            NSApp.terminate(nil)
        }
    }
    
    func applicationWillTerminate(_ notification: Notification) {
    }
    
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}

// MARK: - Test Runner
var ALL: [TR] = []
var currentSuite = ""
func suite(_ name: String, _ body: () -> Void) {
    currentSuite = name
    let bar = String(repeating: "─", count: max(0, 46 - name.count))
    print("\n── \(name) \(bar)")
    body()
}

func t(_ name: String, _ block: () throws -> Void) {
    let t0 = Date()
    do {
        try block()
        let ms = Date().timeIntervalSince(t0) * 1000
        ALL.append(TR(name: name, passed: true, msg: "OK", ms: ms))
        print(String(format: "  ✓ %@ (%.2fms)", name, ms))
    } catch {
        let ms = Date().timeIntervalSince(t0) * 1000
        ALL.append(TR(name: name, passed: false, msg: error.localizedDescription, ms: ms))
        print("  ✗ \(name)")
        print("      → \(error.localizedDescription)")
    }
}

func at(_ name: String, _ block: @escaping () async throws -> Void) {
    let sema = DispatchSemaphore(value: 0)
    let t0 = Date()
    var caught: Error?
    
    Task {
        do {
            try await block()
        } catch {
            caught = error
        }
        
        sema.signal()
    }
    
    sema.wait()
    
    let ms = Date().timeIntervalSince(t0) * 1000
    
    if let e = caught {
        ALL.append(TR(name: name, passed: false, msg: e.localizedDescription, ms: ms))
        print("  ✗ \(name)\n      → \(e.localizedDescription)")
    } else {
        ALL.append(TR(name: name, passed: true, msg: "OK", ms: ms))
        print(String(format: "  ✓ %@ (%.2fms)", name, ms))
    }
}


struct Fail: Error, LocalizedError {
    let msg: String; var errorDescription: String? { msg }
}
func expect(_ c: Bool, _ m: String = "assertion failed") throws { if !c { throw Fail(msg: m) } }
func eq<T: Equatable>(_ a: T, _ b: T, _ m: String = "") throws {
    if a != b { throw Fail(msg: "\(m.isEmpty ? "" : m + ": ")got \(a), want \(b)") }
}
func gt<T: Comparable>(_ a: T, _ b: T, _ m: String = "") throws {
    if a <= b { throw Fail(msg: "\(m.isEmpty ? "" : m + ": ")\(a) not > \(b)") }
}
func lt<T: Comparable>(_ a: T, _ b: T, _ m: String = "") throws {
    if a >= b { throw Fail(msg: "\(m.isEmpty ? "" : m + ": ")\(a) not < \(b)") }
}
func contains(_ s: String, _ sub: String) throws {
    if !s.contains(sub) { throw Fail(msg: "'\(s)' does not contain '\(sub)'") }
}
struct TR { let name: String; let passed: Bool; let msg: String; let ms: Double }
extension AppDelegate {
    
    
    
    
    
    func runTests() async {
        // ════════════════════════════════════════════════════════════
        // MARK: - 1. AppError
        // ════════════════════════════════════════════════════════════
        suite("AppError — централізована система помилок") {
            t("fileNotFound contains path") {
                let e = AppError.fileNotFound(path: "/tmp/ghost.db")
                try contains(e.errorDescription!, "/tmp/ghost.db")
            }
            t("accessDenied contains path") {
                let e = AppError.accessDenied(path: "/Library/TCC")
                try contains(e.errorDescription!, "/Library/TCC")
            }
            t("fullDiskAccessRequired is critical → requiresSettings") {
                try expect(AppError.fullDiskAccessRequired.requiresSystemSettingsAction)
            }
            t("permissionDenied → requiresSettings") {
                try expect(AppError.permissionDenied(permission: .camera).requiresSystemSettingsAction)
            }
            t("analyzerCancelled → no settings") {
                try expect(!AppError.analyzerCancelled.requiresSystemSettingsAction)
            }
            t("analyzerFailed contains analyzer name + reason") {
                let e = AppError.analyzerFailed(analyzer: "JunkAnalyzer", reason: "out of memory")
                try contains(e.errorDescription!, "JunkAnalyzer")
                try contains(e.errorDescription!, "out of memory")
            }
            t("analyzerTimeout contains name") {
                let e = AppError.analyzerTimeout(analyzer: "DiskHealth")
                try contains(e.errorDescription!, "DiskHealth")
            }
            t("ioKitError contains code") {
                let e = AppError.ioKitError(code: -536870212)
                try contains(e.errorDescription!, "-536870212")
            }
            t("syscallFailed contains call name and errno") {
                let e = AppError.syscallFailed(call: "opendir", errno: 13)
                try contains(e.errorDescription!, "opendir")
                try contains(e.errorDescription!, "13")
            }
            t("unsupportedOSVersion contains minimum") {
                let e = AppError.unsupportedOSVersion(minimum: "13.0")
                try contains(e.errorDescription!, "13.0")
            }
            t("ollamaNotInstalled mentions ollama.ai") {
                try contains(AppError.ollamaNotInstalled.errorDescription!, "ollama")
            }
            t("ollamaModelNotFound mentions model name") {
                let e = AppError.ollamaModelNotFound(model: "mistral")
                try contains(e.errorDescription!, "mistral")
            }
            t("llmResponseParsingFailed has description") {
                try expect(!(AppError.llmResponseParsingFailed.errorDescription ?? "").isEmpty)
            }
            t("cacheReadFailed / cacheWriteFailed have description") {
                try expect(!(AppError.cacheReadFailed.errorDescription ?? "").isEmpty)
                try expect(!(AppError.cacheWriteFailed.errorDescription ?? "").isEmpty)
            }
            t("fileDeleteFailed contains path") {
                let e = AppError.fileDeleteFailed(path: "/tmp/big.cache", underlying: nil)
                try contains(e.errorDescription!, "/tmp/big.cache")
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 2. SystemPermission
        // ════════════════════════════════════════════════════════════
        suite("SystemPermission — всі дозволи системи") {
            t("allCases non-empty and contains critical items") {
                let all = SystemPermission.allCases
                try gt(all.count, 0)
                try expect(all.contains(.fullDiskAccess))
                try expect(all.contains(.camera))
                try expect(all.contains(.microphone))
            }
            t("only fullDiskAccess is critical") {
                let critical = SystemPermission.allCases.filter { $0.isCritical }
                try eq(critical.count, 1)
                try eq(critical.first, .fullDiskAccess)
            }
            t("all have non-empty displayName") {
                for p in SystemPermission.allCases {
                    try expect(!p.displayName.isEmpty, "\(p.rawValue) has empty displayName")
                }
            }
            t("all settingsURLs start with x-apple.systempreferences") {
                for p in SystemPermission.allCases {
                    try expect(p.systemSettingsURL.absoluteString.hasPrefix("x-apple.systempreferences"),
                               "\(p.rawValue) bad URL")
                }
            }
            t("camera URL contains Privacy_Camera") {
                try contains(SystemPermission.camera.systemSettingsURL.absoluteString, "Privacy_Camera")
            }
            t("microphone URL contains Privacy_Microphone") {
                try contains(SystemPermission.microphone.systemSettingsURL.absoluteString, "Privacy_Microphone")
            }
            t("fullDiskAccess URL contains AllFiles") {
                try contains(SystemPermission.fullDiskAccess.systemSettingsURL.absoluteString, "AllFiles")
            }
            t("id == rawValue") {
                for p in SystemPermission.allCases {
                    try eq(p.id, p.rawValue)
                }
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 3. DomainModels
        // ════════════════════════════════════════════════════════════
        suite("DomainModels — FileItem, MemoryInfo, DiskInfo, BatteryInfo") {
            t("FileItem UUID uniqueness") {
                let a = FileItem(url: URL(fileURLWithPath: "/a"), name: "a", size: 1,
                                 createdAt: Date(), modifiedAt: Date(), kind: .cache)
                let b = FileItem(url: URL(fileURLWithPath: "/b"), name: "b", size: 1,
                                 createdAt: Date(), modifiedAt: Date(), kind: .cache)
                try expect(a.id != b.id)
            }
            t("FileItem sizeFormatted for 1KB") {
                let item = FileItem(url: URL(fileURLWithPath: "/x"), name: "x", size: 1024,
                                    createdAt: Date(), modifiedAt: Date(), kind: .log)
                try expect(!item.sizeFormatted.isEmpty)
                try expect(item.sizeFormatted.contains("KB") || item.sizeFormatted.contains("kB"))
            }
            t("FileItem sizeFormatted for 1GB") {
                let item = FileItem(url: URL(fileURLWithPath: "/x"), name: "x",
                                    size: 1_073_741_824, createdAt: Date(), modifiedAt: Date(), kind: .media)
                try expect(item.sizeFormatted.contains("GB"))
            }
            t("FileKind rawValue round-trip") {
                for kind in [FileKind.cache, .log, .temp, .archive, .binary, .media, .document, .other] {
                    let restored = FileKind(rawValue: kind.rawValue)
                    try eq(restored, kind)
                }
            }
            t("FileEnumerationOptions.default has sensible values") {
                let opts = FileEnumerationOptions.default
                try expect(!opts.skipHiddenFiles)
                try expect(!opts.followSymlinks)
                try expect(opts.maxDepth == nil)
                try expect(opts.minimumSize == nil)
            }
            t("MemoryInfo usagePercent calculation") {
                let mem = MemoryInfo(totalBytes: 16_000, usedBytes: 8_000, freeBytes: 8_000,
                                     cachedBytes: 0, pressureLevel: .normal)
                try expect(abs(mem.usagePercent - 50.0) < 0.01, "expected 50%, got \(mem.usagePercent)")
            }
            t("MemoryInfo usagePercent zero-safe") {
                let mem = MemoryInfo(totalBytes: 0, usedBytes: 0, freeBytes: 0,
                                     cachedBytes: 0, pressureLevel: .normal)
                try eq(mem.usagePercent, 0.0)
            }
            t("DiskInfo usagePercent calculation") {
                let disk = DiskInfo(name: "Macintosh HD", mountPoint: URL(fileURLWithPath: "/"),
                                    totalBytes: 500_000, freeBytes: 100_000, usedBytes: 400_000,
                                    fileSystemType: "apfs", smart: nil)
                try expect(abs(disk.usagePercent - 80.0) < 0.01, "expected 80%, got \(disk.usagePercent)")
            }
             
            t("StartupItem kind display names non-empty") {
                for kind in [StartupKind.loginItem, .launchAgent, .launchDaemon] {
                    try expect(!kind.rawValue.isEmpty)
                }
            }
            t("PermissionStatus all cases have rawValue") {
                let all: [PermissionStatus] = [.authorized, .denied, .notDetermined, .restricted]
                for s in all { try expect(!s.rawValue.isEmpty) }
            }
            t("AnalyzerProgress clamping") {
                let over = AnalyzerProgress(fraction: 1.5, currentPath: nil, itemsProcessed: 0)
                try eq(over.fraction, 1.0)
                let under = AnalyzerProgress(fraction: -0.5, currentPath: nil, itemsProcessed: 0)
                try eq(under.fraction, 0.0)
            }
            t("AnalyzerProgress.zero and .done") {
                try eq(AnalyzerProgress.zero.fraction, 0.0)
                try eq(AnalyzerProgress.done.fraction, 1.0)
            }
            t("FullScanResult totalReclaimableBytes") {
                var r = FullScanResult()
                r.junkTotalSize = 500_000_000
                r.duplicatesTotalSize = 200_000_000
                try eq(r.totalReclaimableBytes, 700_000_000)
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 4. FileSystemRepository
        // ════════════════════════════════════════════════════════════
        suite("FileSystemRepository — файлова система") {
            t("exists() for home directory") {
                let repo = DefaultFileSystemRepository()
                let home = FileManager.default.homeDirectoryForCurrentUser
                try expect(repo.exists(at: home), "home should exist")
            }
            t("exists() returns false for nonexistent") {
                let repo = DefaultFileSystemRepository()
                let ghost = URL(fileURLWithPath: "/nonexistent/path/\(UUID().uuidString)")
                try expect(!repo.exists(at: ghost))
            }
            at("directorySize for /tmp is >= 0") {
                let repo = DefaultFileSystemRepository()
                let size = try await repo.directorySize(at: URL(fileURLWithPath: "/private/tmp"))
                try expect(size >= 0)
            }
            at("attributes of existing file") {
                let repo = DefaultFileSystemRepository()
                let url = URL(fileURLWithPath: "/usr/bin/swift")
                if FileManager.default.fileExists(atPath: url.path) {
                    let attrs = try await repo.attributes(at: url)
                    try gt(attrs.size, Int64(0))
                    try expect(!attrs.isDirectory)
                }
            }
            at("enumerateFiles streams items from /usr/bin") {
                let repo = DefaultFileSystemRepository()
                let url = URL(fileURLWithPath: "/usr/bin")
                var count = 0
                let stream = try await repo.enumerateFiles(at: url, options: .default)
                for try await _ in stream {
                    count += 1
                    if count >= 5 { break }
                }
                try gt(count, 0, "should find binaries in /usr/bin")
            }
            at("enumerateFiles respects minimumSize filter") {
                let repo = DefaultFileSystemRepository()
                let url = URL(fileURLWithPath: "/usr/bin")
                var options = FileEnumerationOptions.default
                options = FileEnumerationOptions(
                    skipHiddenFiles: false, followSymlinks: false,
                    maxDepth: nil, minimumSize: 1_000_000,   // 1MB minimum
                    olderThan: nil, fileKindFilter: nil
                )
                var allPass = true
                let stream = try await repo.enumerateFiles(at: url, options: options)
                for try await item in stream {
                    if item.size < 1_000_000 { allPass = false; break }
                }
                try expect(allPass, "all returned items should be >= 1MB")
            }
            at("moveToTrash creates file in Trash and returns URL") {
                // Створюємо тимчасовий файл і trashuємо його
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mac_test_\(UUID().uuidString).txt")
                try "test".write(to: tmp, atomically: true, encoding: .utf8)
                let repo = DefaultFileSystemRepository()
                let trashed = try await repo.moveToTrash([tmp])
                try expect(!trashed.isEmpty, "should return trashed URL")
                // Прибираємо за собою
                try? FileManager.default.removeItem(at: trashed.first!)
            }
            at("delete permanently removes file") {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("mac_del_\(UUID().uuidString).txt")
                try "data".write(to: tmp, atomically: true, encoding: .utf8)
                let repo = DefaultFileSystemRepository()
                try await repo.delete([tmp])
                try expect(!FileManager.default.fileExists(atPath: tmp.path), "file should be gone")
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 5. SystemInfoRepository — RAM, CPU, Disk
        // ════════════════════════════════════════════════════════════
        suite("SystemInfoRepository — системні метрики") {
            at("memoryUsage — total >= 4 GB") {
                let repo = DefaultSystemInfoRepository()
                let info = try await repo.memoryUsage()
                try gt(info.totalBytes, Int64(4) * 1024 * 1024 * 1024)
                try expect(info.usedBytes >= 0)
                try expect(info.freeBytes >= 0)
                let sum = info.usedBytes + info.freeBytes + info.cachedBytes
                // sum can differ from total due to inactive/wired split — just check reasonable
                try lt(info.usagePercent, 101.0)
                try gt(info.usagePercent, -1.0)
                print(String(format: "      RAM: %.1f GB total, %.1f%% used",
                             Double(info.totalBytes) / 1e9, info.usagePercent))
            }
            at("cpuUsage — has cores > 0, non-empty model") {
                let repo = DefaultSystemInfoRepository()
                let cpu = try await repo.cpuUsage()
                try gt(cpu.coreCount, 0)
                try expect(!cpu.modelName.isEmpty)
                print("      CPU: \(cpu.coreCount) cores — \(cpu.modelName)")
            }
            at("diskInfo for root — total > 100 GB, usage 0-100%") {
                let repo = DefaultSystemInfoRepository()
                let disk = try await repo.diskInfo(for: URL(fileURLWithPath: "/"))
                try gt(disk.totalBytes, Int64(100) * 1024 * 1024 * 1024)
                try gt(disk.freeBytes, Int64(0))
                try lt(disk.usagePercent, 100.1)
                try gt(disk.usagePercent, -0.1)
                print(String(format: "      Disk: %.0f GB total, %.1f%% used",
                             Double(disk.totalBytes) / 1e9, disk.usagePercent))
            }
             
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 6. ScanCacheRepository
        // ════════════════════════════════════════════════════════════
        suite("ScanCacheRepository — кешування результатів") {
            struct Payload: Codable, Equatable { let text: String; let num: Int }
            
            t("save + load round-trip (Codable struct)") {
                let cache = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let obj = Payload(text: "hello", num: 42)
                try cache.save(obj, forKey: "key1")
                let loaded = try cache.load(forKey: "key1", as: Payload.self)
                try eq(loaded, obj)
            }
            t("missing key returns nil") {
                let cache = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let r = try cache.load(forKey: "ghost", as: String.self)
                try expect(r == nil)
            }
            t("invalidate removes entry") {
                let cache = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                try cache.save("data", forKey: "k")
                cache.invalidate(forKey: "k")
                try expect(try cache.load(forKey: "k", as: String.self) == nil)
            }
            t("lastScanDate nil before save") {
                let cache = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                try expect(cache.lastScanDate(forKey: "x") == nil)
            }
            t("lastScanDate set after save") {
                let cache = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                try cache.save(1, forKey: "x")
                try expect(cache.lastScanDate(forKey: "x") != nil)
            }
            t("multiple keys are independent") {
                let cache = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                try cache.save("A", forKey: "k1")
                try cache.save("B", forKey: "k2")
                cache.invalidate(forKey: "k1")
                let k1 = try cache.load(forKey: "k1", as: String.self)
                let k2 = try cache.load(forKey: "k2", as: String.self)
                try expect(k1 == nil)
                try eq(k2, "B")
            }
            t("save array of Codable") {
                let cache = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let arr = [Payload(text: "a", num: 1), Payload(text: "b", num: 2)]
                try cache.save(arr, forKey: "arr")
                let loaded = try cache.load(forKey: "arr", as: [Payload].self)
                try eq(loaded?.count, 2)
            }
            t("CodableFileItem round-trip") {
                let original = FileItem(
                    url: URL(fileURLWithPath: "/tmp/test.log"),
                    name: "test.log", size: 4096,
                    createdAt: Date(timeIntervalSince1970: 0),
                    modifiedAt: Date(timeIntervalSince1970: 1000),
                    kind: .log
                )
                let codable = CodableFileItem(original)
                let restored = codable.fileItem
                try eq(restored.name, original.name)
                try eq(restored.size, original.size)
                try eq(restored.kind, original.kind)
                try eq(restored.url.path, original.url.path)
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 7. ScanJunkUseCase
        // ════════════════════════════════════════════════════════════
        suite("ScanJunkUseCase — пошук сміттєвих файлів") {
            at("execute returns Output with non-negative size") {
                let fsRepo = DefaultFileSystemRepository()
                let cacheRepo = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let useCase = ScanJunkUseCase(fileSystemRepo: fsRepo, cacheRepo: cacheRepo)
                
                var progressCalled = false
                let output = try await useCase.execute(forceRescan: true) { _, _ in
                    progressCalled = true
                }
                try expect(output.totalSize >= 0)
                try expect(output.totalSize == output.items.reduce(0) { $0 + $1.size })
                try expect(progressCalled || output.items.isEmpty)
                print("      Junk: \(output.items.count) items, \(ByteCountFormatter.string(fromByteCount: output.totalSize, countStyle: .file))")
            }
            at("second call uses cache") {
                let fsRepo = DefaultFileSystemRepository()
                let cacheRepo = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let useCase = ScanJunkUseCase(fileSystemRepo: fsRepo, cacheRepo: cacheRepo)
                
                _ = try await useCase.execute(forceRescan: true) { _, _ in }
                let cached = try await useCase.execute(forceRescan: false) { _, _ in }
                try expect(cached.fromCache, "second call should use cache")
            }
            at("forceRescan bypasses cache") {
                let fsRepo = DefaultFileSystemRepository()
                let cacheRepo = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let useCase = ScanJunkUseCase(fileSystemRepo: fsRepo, cacheRepo: cacheRepo)
                
                _ = try await useCase.execute(forceRescan: true) { _, _ in }
                let fresh = try await useCase.execute(forceRescan: true) { _, _ in }
                try expect(!fresh.fromCache, "forceRescan should bypass cache")
            }
            at("all returned items have valid URLs") {
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = ScanJunkUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(forceRescan: true) { _, _ in }
                for item in out.items.prefix(20) {
                    try expect(!item.url.path.isEmpty)
                    try expect(!item.name.isEmpty)
                    try expect(item.size >= 0)
                }
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 8. ScanLargeFilesUseCase
        // ════════════════════════════════════════════════════════════
        suite("ScanLargeFilesUseCase — великі файли") {
            at("execute on /usr/bin with 0MB minimum finds files") {
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = ScanLargeFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(in: URL(fileURLWithPath: "/usr/bin"),
                                               minimumSizeMB: 0) { _, _ in }
                try gt(out.items.count, 0)
                try eq(out.totalSize, out.items.reduce(0) { $0 + $1.size })
                print("      Large files in /usr/bin: \(out.items.count)")
            }
            at("items are sorted by size descending") {
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = ScanLargeFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(in: URL(fileURLWithPath: "/usr/bin"),
                                               minimumSizeMB: 0) { _, _ in }
                for i in 1..<out.items.count {
                    try expect(out.items[i-1].size >= out.items[i].size,
                               "items not sorted: \(out.items[i-1].size) < \(out.items[i].size)")
                }
            }
            at("50MB minimum filters correctly") {
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = ScanLargeFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(in: FileManager.default.homeDirectoryForCurrentUser,
                                               minimumSizeMB: 50) { _, _ in }
                for item in out.items.prefix(10) {
                    try expect(item.size >= 50 * 1024 * 1024,
                               "\(item.name) (\(item.size)) is < 50MB")
                }
                print("      Files > 50MB in home: \(out.items.count)")
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 9. ScanDuplicatesUseCase
        // ════════════════════════════════════════════════════════════
        suite("ScanDuplicatesUseCase — пошук дублікатів") {
            at("finds duplicates in synthetic temp directory") {
                // Створюємо 3 ідентичних файли і 1 унікальний
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("dup_test_\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                
                let content = "duplicate content 12345"
                for i in 1...3 {
                    let f = dir.appendingPathComponent("dup\(i).txt")
                    try content.write(to: f, atomically: true, encoding: .utf8)
                }
                let unique = dir.appendingPathComponent("unique.txt")
                try "different content xyz".write(to: unique, atomically: true, encoding: .utf8)
                
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = ScanDuplicatesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(in: dir, minimumSizeBytes: 0) { _, _ in }
                
                try eq(out.groupCount, 1, "should find 1 group of duplicates")
                try eq(out.groups.first?.count, 3, "group should have 3 files")
                try gt(out.totalWastedBytes, Int64(0))
                
                // Cleanup
                try? FileManager.default.removeItem(at: dir)
            }
            at("no duplicates returns empty output") {
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("nodup_\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                for i in 1...3 {
                    let f = dir.appendingPathComponent("file\(i).txt")
                    try "content_\(i)_unique".write(to: f, atomically: true, encoding: .utf8)
                }
                
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = ScanDuplicatesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(in: dir, minimumSizeBytes: 0) { _, _ in }
                
                try eq(out.groupCount, 0)
                try eq(out.totalWastedBytes, Int64(0))
                try? FileManager.default.removeItem(at: dir)
            }
            at("wastedBytes = sum - one per group") {
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("dup2_\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                
                let content = String(repeating: "X", count: 1000)
                for i in 1...4 {
                    try content.write(to: dir.appendingPathComponent("f\(i).txt"),
                                      atomically: true, encoding: .utf8)
                }
                
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = ScanDuplicatesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(in: dir, minimumSizeBytes: 0) { _, _ in }
                
                // 4 files × 1000 bytes — 1 (keep) = 3000 bytes wasted
                if let group = out.groups.first {
                    let perFile = group[0].size
                    let expected = Int64(group.count - 1) * perFile
                    try eq(out.totalWastedBytes, expected,
                           "wasted=\(out.totalWastedBytes), expected=\(expected)")
                }
                try? FileManager.default.removeItem(at: dir)
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 10. CleanFilesUseCase
        // ════════════════════════════════════════════════════════════
        suite("CleanFilesUseCase — очищення файлів") {
            at("moveToTrash strategy — file disappears from original path") {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("clean_test_\(UUID().uuidString).txt")
                try "clean me".write(to: tmp, atomically: true, encoding: .utf8)
                
                let item = FileItem(url: tmp, name: tmp.lastPathComponent, size: 8,
                                    createdAt: Date(), modifiedAt: Date(), kind: .temp)
                
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = CleanFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                
                var progressValues: [Double] = []
                let out = try await uc.execute(items: [item], strategy: .moveToTrash) { p in
                    progressValues.append(p)
                }
                
                try eq(out.cleanedItems.count, 1)
                try eq(out.failedItems.count, 0)
                try eq(out.freedBytes, Int64(8))
                try expect(!FileManager.default.fileExists(atPath: tmp.path))
                try expect(progressValues.contains(1.0))
                // Cleanup trash
                if let trashURL = out.cleanedItems.first?.url {
                    try? FileManager.default.removeItem(at: trashURL)
                }
            }
            at("permanent delete — file gone completely") {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("perm_del_\(UUID().uuidString).bin")
                try Data(repeating: 0xFF, count: 512).write(to: tmp)
                let item = FileItem(url: tmp, name: tmp.lastPathComponent, size: 512,
                                    createdAt: Date(), modifiedAt: Date(), kind: .temp)
                
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = CleanFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(items: [item], strategy: .permanent) { _ in }
                
                try eq(out.cleanedItems.count, 1)
                try expect(!FileManager.default.fileExists(atPath: tmp.path))
            }
            at("missing file goes to failedItems") {
                let ghost = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).tmp")
                let item = FileItem(url: ghost, name: "ghost.tmp", size: 0,
                                    createdAt: Date(), modifiedAt: Date(), kind: .temp)
                
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = CleanFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(items: [item], strategy: .permanent) { _ in }
                
                try eq(out.failedItems.count, 1)
                try eq(out.cleanedItems.count, 0)
                try eq(out.freedBytes, Int64(0))
            }
            at("mixed items — some clean some fail") {
                let good = FileManager.default.temporaryDirectory
                    .appendingPathComponent("good_\(UUID().uuidString).txt")
                try "ok".write(to: good, atomically: true, encoding: .utf8)
                let bad = URL(fileURLWithPath: "/nonexistent/bad_\(UUID().uuidString).txt")
                
                let items = [
                    FileItem(url: good, name: good.lastPathComponent, size: 2,
                             createdAt: Date(), modifiedAt: Date(), kind: .temp),
                    FileItem(url: bad,  name: bad.lastPathComponent,  size: 0,
                             createdAt: Date(), modifiedAt: Date(), kind: .temp),
                ]
                
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = CleanFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(items: items, strategy: .permanent) { _ in }
                
                try eq(out.cleanedItems.count, 1)
                try eq(out.failedItems.count, 1)
            }
            at("freedBytes sums correctly across multiple files") {
                var tmpFiles: [URL] = []
                for i in 1...5 {
                    let f = FileManager.default.temporaryDirectory
                        .appendingPathComponent("size_test_\(i)_\(UUID().uuidString).bin")
                    try Data(repeating: UInt8(i), count: 100).write(to: f)
                    tmpFiles.append(f)
                }
                let items = tmpFiles.map {
                    FileItem(url: $0, name: $0.lastPathComponent, size: 100,
                             createdAt: Date(), modifiedAt: Date(), kind: .temp)
                }
                let fsRepo = DefaultFileSystemRepository()
                let cache  = DefaultScanCacheRepository(suiteName: "test.\(UUID().uuidString)")
                let uc = CleanFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cache)
                let out = try await uc.execute(items: items, strategy: .permanent) { _ in }
                try eq(out.freedBytes, Int64(500))
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 11. StartupItems
        // ════════════════════════════════════════════════════════════
        suite("StartupItemsRepository — LaunchAgents і Daemons") {
            at("allStartupItems returns array (may be empty without FDA)") {
                let repo = DefaultStartupRepository()
                let items = try await repo.allStartupItems()
                try expect(items.count >= 0)  // may be empty without Full Disk Access
                print("      Startup items found: \(items.count)")
            }
            at("all items have non-empty label") {
                let repo = DefaultStartupRepository()
                let items = try await repo.allStartupItems()
                for item in items.prefix(10) {
                    try expect(!item.label.isEmpty, "item has empty label")
                }
            }
            at("all items have valid kind") {
                let repo = DefaultStartupRepository()
                let items = try await repo.allStartupItems()
                let validKinds: [StartupKind] = [.loginItem, .launchAgent, .launchDaemon]
                for item in items.prefix(10) {
                    try expect(validKinds.contains(item.kind))
                }
            }
            at("ScanStartupItemsUseCase.execute aggregates correctly") {
                let repo = DefaultStartupRepository()
                let uc = ScanStartupItemsUseCase(startupRepo: repo)
                let out = try await uc.execute()
                try eq(out.allItems.count, out.agentCount + out.daemonCount + out.loginItemCount)
                try expect(out.enabledCount <= out.allItems.count)
                print("      Agents: \(out.agentCount), Daemons: \(out.daemonCount), Login: \(out.loginItemCount)")
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 12. PrivacyRepository + ScanPrivacyUseCase
        // ════════════════════════════════════════════════════════════
        suite("PrivacyRepository — дозволи і TCC") {
            at("permissionStatus returns valid enum for all permissions") {
                let repo = DefaultPrivacyRepository()
                let valid: [PermissionStatus] = [.authorized, .denied, .notDetermined, .restricted]
                for p in SystemPermission.allCases {
                    let status = await repo.permissionStatus(for: p)
                    try expect(valid.contains(status), "\(p.rawValue) returned invalid status")
                }
            }
            at("fullDiskAccess status is deterministic") {
                let repo = DefaultPrivacyRepository()
                let s1 = await repo.permissionStatus(for: .fullDiskAccess)
                let s2 = await repo.permissionStatus(for: .fullDiskAccess)
                try eq(s1, s2, "FDA status should be stable")
                print("      Full Disk Access: \(s1.rawValue)")
            }
            at("ScanPrivacyUseCase.execute produces summaries for all permissions") {
                let repo = DefaultPrivacyRepository()
                let uc = ScanPrivacyUseCase(privacyRepo: repo)
                let out = try await uc.execute()
                try eq(out.summaries.count, SystemPermission.allCases.count)
                print("      Critical issues: \(out.criticalIssues.map { $0.rawValue })")
                print("      Full Disk Access: \(out.hasFullDiskAccess)")
            }
            at("ScanPrivacyUseCase.criticalIssues only contains isCritical permissions") {
                let repo = DefaultPrivacyRepository()
                let uc = ScanPrivacyUseCase(privacyRepo: repo)
                let out = try await uc.execute()
                for p in out.criticalIssues {
                    try expect(p.isCritical, "\(p.rawValue) is not critical")
                }
            }
            
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 13. AppRepository
        // ════════════════════════════════════════════════════════════
         
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 15. PermissionManager
        // ════════════════════════════════════════════════════════════
        suite("PermissionManager — централізований менеджер дозволів") {
            at("status() for all permissions returns valid enum") {
                let mgr = PermissionManager.shared
                for p in SystemPermission.allCases {
                    let s = await mgr.status(for: p)
                    let valid: [PermissionStatus] = [.authorized, .denied, .notDetermined, .restricted]
                    try expect(valid.contains(s), "\(p.rawValue) invalid status")
                }
            }
            t("hasFullDiskAccess is Bool") {
                let mgr = PermissionManager.shared
                let _ = mgr.hasFullDiskAccess   // should not crash, just read
                print("      FDA: \(PermissionManager.shared.hasFullDiskAccess)")
            }
            at("missingCriticalPermissions only returns critical ones") {
                let mgr = PermissionManager.shared
                let missing = await mgr.missingCriticalPermissions()
                for p in missing {
                    try expect(p.isCritical)
                }
            }
        }
        
        
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 17. OllamaLLMRepository
        // ════════════════════════════════════════════════════════════
        suite("OllamaLLMRepository — локальний LLM") {
            at("isAvailable — no crash, returns Bool") {
                let repo = OllamaLLMRepository(modelName: "llama3.2")
                let available = await repo.isAvailable()
                print("      Ollama available: \(available)")
            }
            at("MockLLMRepository.isAvailable = true") {
                let mock = MockLLMRepository()
                try expect(await mock.isAvailable())
            }
            at("MockLLMRepository streams non-empty tokens") {
                let mock = MockLLMRepository()
                var tokens: [String] = []
                for try await t in mock.sendMessage(systemPrompt: "sys", userMessage: "hi") {
                    tokens.append(t)
                }
                try gt(tokens.count, 0)
            }
            at("MockLLMRepository full response is coherent") {
                let mock = MockLLMRepository()
                var full = ""
                for try await t in mock.sendMessage(systemPrompt: "", userMessage: "test") {
                    full += t
                }
                try gt(full.count, 10, "response too short")
                print("      Mock response: \(full.prefix(60))...")
            }
            at("MockLLMRepository.availableModels has llama3.2") {
                let mock = MockLLMRepository()
                let models = try await mock.availableModels()
                try expect(models.contains("llama3.2"))
            }
            at("OllamaLLMRepository.availableModels throws gracefully if offline") {
                let repo = OllamaLLMRepository(modelName: "nonexistent")
                do {
                    let models = try await repo.availableModels()
                    print("      Models: \(models)")
                } catch {
                    // Expected if Ollama not running
                    print("      Ollama offline (expected): \(error.localizedDescription)")
                }
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 18. AnalyzerProgress & ProgressTracker logic
        // ════════════════════════════════════════════════════════════
        suite("AnalyzerProgress і ProgressTracker — прогрес сканування") {
            t("fraction clamped to 0-1") {
                let over  = AnalyzerProgress(fraction: 1.5,  currentPath: nil, itemsProcessed: 0)
                let under = AnalyzerProgress(fraction: -0.5, currentPath: nil, itemsProcessed: 0)
                try eq(over.fraction,  1.0)
                try eq(under.fraction, 0.0)
            }
            t("ProgressTracker weighted sum — all zero = 0") {
                let w: [String: Double] = ["junk": 0.4, "system": 0.2, "large": 0.25, "dup": 0.15]
                let f: [String: Double] = [:]
                let overall = w.reduce(0.0) { $0 + $1.value * (f[$1.key] ?? 0) }
                try eq(overall, 0.0)
            }
            t("ProgressTracker weighted sum — all 1.0 = 1.0") {
                let w: [String: Double] = ["junk": 0.4, "system": 0.2, "large": 0.25, "dup": 0.15]
                let f: [String: Double] = ["junk": 1, "system": 1, "large": 1, "dup": 1]
                let overall = w.reduce(0.0) { $0 + $1.value * (f[$1.key] ?? 0) }
                try expect(abs(overall - 1.0) < 0.001)
            }
            t("ProgressTracker partial — half done") {
                let w: [String: Double] = ["a": 0.5, "b": 0.5]
                let f: [String: Double] = ["a": 1.0, "b": 0.0]
                let overall = w.reduce(0.0) { $0 + $1.value * (f[$1.key] ?? 0) }
                try expect(abs(overall - 0.5) < 0.001)
            }
            t("ScanPhase rawValues non-empty") {
                let phases: [ScanPhase] = [.idle, .scanning, .processing, .completed, .cancelled, .failed]
                for p in phases { try expect(!p.rawValue.isEmpty) }
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 19. MonitorSystemUseCase
        // ════════════════════════════════════════════════════════════
        suite("MonitorSystemUseCase — real-time моніторинг") {
            at("startMonitoring emits at least one snapshot") {
                let repo = DefaultSystemInfoRepository()
                let uc = MonitorSystemUseCase(systemInfoRepo: repo)
                var snapshots: [MonitorSystemUseCase.SystemSnapshot] = []
                
                let stream = uc.startMonitoring(interval: 0.1)
                for await snap in stream {
                    snapshots.append(snap)
                    if snapshots.count >= 2 { break }
                }
                uc.stopMonitoring()
                
                try gt(snapshots.count, 0)
                try gt(snapshots[0].memory.totalBytes, Int64(0))
                print("      Snapshots received: \(snapshots.count)")
            }
            at("snapshots have increasing timestamps") {
                let repo = DefaultSystemInfoRepository()
                let uc = MonitorSystemUseCase(systemInfoRepo: repo)
                var times: [Date] = []
                
                for await snap in uc.startMonitoring(interval: 0.05) {
                    times.append(snap.timestamp)
                    if times.count >= 3 { break }
                }
                uc.stopMonitoring()
                
                for i in 1..<times.count {
                    try expect(times[i] >= times[i-1], "timestamps not monotonic")
                }
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - 20. Integration: Full pipeline
        // ════════════════════════════════════════════════════════════
        suite("Integration — повний pipeline від scan до clean") {
            at("scan → select → clean → cache invalidated") {
                let fsRepo    = DefaultFileSystemRepository()
                let cacheRepo = DefaultScanCacheRepository(suiteName: "int.\(UUID().uuidString)")
                let scanUC    = ScanJunkUseCase(fileSystemRepo: fsRepo, cacheRepo: cacheRepo)
                let cleanUC   = CleanFilesUseCase(fileSystemRepo: fsRepo, cacheRepo: cacheRepo)
                
                // 1. Scan
                let scanOut = try await scanUC.execute(forceRescan: true) { _, _ in }
                
                // 2. Create a temp file to simulate a junk item
                let tmpFile = FileManager.default.temporaryDirectory
                    .appendingPathComponent("integration_\(UUID().uuidString).cache")
                try "junk data".write(to: tmpFile, atomically: true, encoding: .utf8)
                let junkItem = FileItem(url: tmpFile, name: tmpFile.lastPathComponent, size: 9,
                                        createdAt: Date(), modifiedAt: Date(), kind: .cache)
                
                // 3. Clean
                let cleanOut = try await cleanUC.execute(items: [junkItem], strategy: .permanent) { _ in }
                try eq(cleanOut.cleanedItems.count, 1)
                try expect(!FileManager.default.fileExists(atPath: tmpFile.path))
                
                // 4. Cache should be invalidated after clean
                let cachedDate = cacheRepo.lastScanDate(forKey: "junk_scan")
                try expect(cachedDate == nil, "cache should be cleared after clean")
            }
            
            
             
            at("startup + apps combined output") {
                let startupRepo = DefaultStartupRepository()
                let appRepo     = DefaultAppRepository()
                let startupUC   = ScanStartupItemsUseCase(startupRepo: startupRepo)
                let appsUC      = ScanAppsUseCase(appRepo: appRepo)
                
                async let startup = try startupUC.execute()
                async let apps    = try appsUC.execute { _ in }
                
                let (s, a) = try await (startup, apps)
                
                try expect(s.allItems.count >= 0)
                try gt(a.apps.count, 0)
                
                print("      Startup items: \(s.allItems.count), Apps: \(a.apps.count)")
                print("      Total apps size: \(ByteCountFormatter.string(fromByteCount: a.totalSizeBytes, countStyle: .file))")
            }
        }
        
        // ════════════════════════════════════════════════════════════
        // MARK: - Summary
        // ════════════════════════════════════════════════════════════
        let passed  = ALL.filter { $0.passed }.count
        let failed  = ALL.filter { !$0.passed }.count
        let total   = ALL.count
        let totalMs = ALL.reduce(0.0) { $0 + $1.ms }
        
        print("\n╔══════════════════════════════════════════════════╗")
        print(String(format: "║  Results: %d/%d passed  (%d failed)  %.0fms total",
                     passed, total, failed, totalMs))
        print("╚══════════════════════════════════════════════════╝")
        
        if failed > 0 {
            print("\nFailed tests:")
            for r in ALL where !r.passed {
                print("  ✗ [\(r.name)]")
                print("      \(r.msg)")
            }
            exit(1)
        } else {
            print("\n✓ All \(total) tests passed")
            exit(0)
        }
        
    }
}
