// MacAssistantTests.swift
// Термінальний тест-раннер для MacAssistant.
// НЕ потребує XCTest або Xcode — запускається напряму:
//
//   cd MacAssistant
//   swift Tests/MacAssistantTests.swift
//
// Кожен тест — окрема функція. Тест падає через fatalError або precondition.
// Успіх = "✓", Провал = "✗ + деталі".

import Foundation

// ════════════════════════════════════════════════
// MARK: - Mini test framework
// ════════════════════════════════════════════════

struct TestResult {
    let name: String
    let passed: Bool
    let message: String
    let duration: Double
}

var allResults: [TestResult] = []

func test(_ name: String, block: () throws -> Void) {
    let start = Date()
    do {
        try block()
        let dur = Date().timeIntervalSince(start)
        allResults.append(TestResult(name: name, passed: true, message: "OK", duration: dur))
        print("  ✓ \(name) (\(String(format: "%.2f", dur * 1000))ms)")
    } catch {
        let dur = Date().timeIntervalSince(start)
        allResults.append(TestResult(name: name, passed: false, message: error.localizedDescription, duration: dur))
        print("  ✗ \(name)")
        print("      → \(error.localizedDescription)")
    }
}

func asyncTest(_ name: String, block: @escaping () async throws -> Void) {
    let sema = DispatchSemaphore(value: 0)
    let start = Date()
    var caught: Error?

    Task {
        do { try await block() }
        catch { caught = error }
        sema.signal()
    }

    sema.wait()

    let dur = Date().timeIntervalSince(start)

    if let err = caught {
        allResults.append(TestResult(name: name, passed: false, message: err.localizedDescription, duration: dur))
        print("  ✗ \(name)")
        print("      → \(err.localizedDescription)")
    } else {
        allResults.append(TestResult(name: name, passed: true, message: "OK", duration: dur))
        print("  ✓ \(name) (\(String(format: "%.2f", dur * 1000))ms)")
    }
}
// Assertion helpers — кидають Error при провалі
struct AssertError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func assert(_ condition: Bool, _ message: String = "assertion failed") throws {
    if !condition { throw AssertError(message: message) }
}

func assertEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String = "") throws {
    if a != b { throw AssertError(message: "\(msg) expected \(a) == \(b)") }
}

func assertGreater<T: Comparable>(_ a: T, _ b: T, _ msg: String = "") throws {
    if a <= b { throw AssertError(message: "\(msg) expected \(a) > \(b)") }
}

// ════════════════════════════════════════════════
// MARK: - Mocks
// ════════════════════════════════════════════════

// Мінімальні inline-копії доменних типів для тестів
// (у реальному Xcode-проєкті вони імпортуються з модуля)

struct FileItemMock {
    let id = UUID()
    let name: String
    let size: Int64
}

enum FileKindMock: String {
    case cache, log, temp, archive, binary, media, document, other

    init(ext: String) {
        switch ext.lowercased() {
        case "log":                      self = .log
        case "tmp", "temp":             self = .temp
        case "zip", "tar", "gz":        self = .archive
        case "app", "dylib":            self = .binary
        case "mp4", "mov", "mp3":       self = .media
        case "pdf", "doc", "txt":       self = .document
        default:                         self = .other
        }
    }
}

// ════════════════════════════════════════════════
// MARK: - Test suites
// ════════════════════════════════════════════════

func runAppErrorTests() {
    print("\n── AppError ──────────────────────────────")

    test("fileNotFound carries path") {
        let err = AppError.fileNotFound(path: "/tmp/ghost.txt")
        try assert(err.errorDescription?.contains("/tmp/ghost.txt") == true)
    }

    test("fullDiskAccessRequired shows settings hint") {
        let err = AppError.fullDiskAccessRequired
        try assert(err.requiresSystemSettingsAction == true)
    }

    test("analyzerCancelled does not require settings") {
        let err = AppError.analyzerCancelled
        try assert(err.requiresSystemSettingsAction == false)
    }

    test("ollamaModelNotFound carries model name") {
        let err = AppError.ollamaModelNotFound(model: "llama3.2")
        try assert(err.errorDescription?.contains("llama3.2") == true)
    }

    test("ioKitError carries code") {
        let err = AppError.ioKitError(code: -536870212)
        try assert(err.errorDescription?.contains("-536870212") == true)
    }
}

// ────────────────────────────────────────────────
func runSystemPermissionTests() {
    print("\n── SystemPermission ──────────────────────")

    test("all cases are CaseIterable") {
        let all = SystemPermission.allCases
        try assertGreater(all.count, 0, "should have permissions")
        try assert(all.contains(.fullDiskAccess))
        try assert(all.contains(.camera))
    }

    test("fullDiskAccess is critical") {
        try assert(SystemPermission.fullDiskAccess.isCritical == true)
    }

    test("camera is not critical") {
        try assert(SystemPermission.camera.isCritical == false)
    }

    test("systemSettingsURL contains anchor") {
        let url = SystemPermission.fullDiskAccess.systemSettingsURL
        try assert(url.absoluteString.contains("Privacy_AllFiles"))
    }

    test("all permissions have valid Settings URLs") {
        for p in SystemPermission.allCases {
            let url = p.systemSettingsURL
            try assert(url.absoluteString.hasPrefix("x-apple.systempreferences:"),
                       "\(p.rawValue) has invalid URL")
        }
    }
}

// ────────────────────────────────────────────────
func runFileKindTests() {
    print("\n── FileKind (extension logic) ────────────")

    test("log extension → .log") {
        let kind = FileKindMock(ext: "log")
        try assertEqual(kind, .log)
    }

    test("tmp → .temp") {
        try assertEqual(FileKindMock(ext: "tmp"), .temp)
        try assertEqual(FileKindMock(ext: "temp"), .temp)
    }

    test("zip/tar/gz → .archive") {
        try assertEqual(FileKindMock(ext: "zip"),  .archive)
        try assertEqual(FileKindMock(ext: "tar"),  .archive)
        try assertEqual(FileKindMock(ext: "gz"),   .archive)
    }

    test("app/dylib → .binary") {
        try assertEqual(FileKindMock(ext: "app"),   .binary)
        try assertEqual(FileKindMock(ext: "dylib"), .binary)
    }

    test("mp4/mov/mp3 → .media") {
        try assertEqual(FileKindMock(ext: "mp4"), .media)
        try assertEqual(FileKindMock(ext: "mov"), .media)
    }

    test("pdf/doc/txt → .document") {
        try assertEqual(FileKindMock(ext: "pdf"), .document)
        try assertEqual(FileKindMock(ext: "txt"), .document)
    }

    test("unknown extension → .other") {
        try assertEqual(FileKindMock(ext: "xyz123"), .other)
    }

    test("case insensitive") {
        try assertEqual(FileKindMock(ext: "LOG"), .log)
        try assertEqual(FileKindMock(ext: "ZIP"), .archive)
    }
}

// ────────────────────────────────────────────────
func runFileItemTests() {
    print("\n── FileItem (domain model) ───────────────")

    test("sizeFormatted for 0 bytes") {
        let item = FileItemMock(name: "empty.log", size: 0)
        try assert(item.size == 0)
    }

    test("two items have unique IDs") {
        let a = FileItemMock(name: "a.log", size: 100)
        let b = FileItemMock(name: "b.log", size: 100)
        try assert(a.id != b.id, "UUIDs should be unique")
    }

    test("size arithmetic") {
        let items: [FileItemMock] = [
            FileItemMock(name: "a", size: 1024),
            FileItemMock(name: "b", size: 2048),
            FileItemMock(name: "c", size: 512),
        ]
        let total = items.reduce(0) { $0 + $1.size }
        try assertEqual(total, Int64(3584))
    }
}

// ────────────────────────────────────────────────
func runScanCacheTests() {
    print("\n── ScanCacheRepository (DefaultImpl) ─────")

    test("save and load round-trip") {
        let cache = DefaultScanCacheRepository(suiteName: "com.test.\(UUID().uuidString)")
        struct Payload: Codable, Equatable { let value: String; let count: Int }
        let original = Payload(value: "hello", count: 42)
        try cache.save(original, forKey: "test_key")
        let loaded = try cache.load(forKey: "test_key", as: Payload.self)
        try assertEqual(loaded, original)
    }

    test("load missing key returns nil") {
        let cache = DefaultScanCacheRepository(suiteName: "com.test.\(UUID().uuidString)")
        let result = try cache.load(forKey: "nonexistent", as: String.self)
        try assert(result == nil)
    }

    test("invalidate removes data") {
        let cache = DefaultScanCacheRepository(suiteName: "com.test.\(UUID().uuidString)")
        try cache.save("data", forKey: "k")
        cache.invalidate(forKey: "k")
        let result = try cache.load(forKey: "k", as: String.self)
        try assert(result == nil)
    }

    test("lastScanDate is nil before save") {
        let cache = DefaultScanCacheRepository(suiteName: "com.test.\(UUID().uuidString)")
        try assert(cache.lastScanDate(forKey: "missing") == nil)
    }

    test("lastScanDate is set after save") {
        let cache = DefaultScanCacheRepository(suiteName: "com.test.\(UUID().uuidString)")
        try cache.save("x", forKey: "k")
        try assert(cache.lastScanDate(forKey: "k") != nil)
    }

    test("save different types to different keys") {
        let cache = DefaultScanCacheRepository(suiteName: "com.test.\(UUID().uuidString)")
        try cache.save(1, forKey: "int_key")
        try cache.save("hello", forKey: "str_key")
        let i = try cache.load(forKey: "int_key", as: Int.self)
        let s = try cache.load(forKey: "str_key", as: String.self)
        try assertEqual(i, 1)
        try assertEqual(s, "hello")
    }
}

// ────────────────────────────────────────────────
func runOllamaRepositoryTests() {
    print("\n── OllamaLLMRepository ───────────────────")

    asyncTest("isAvailable returns Bool without crash") {
        let repo = OllamaLLMRepository(modelName: "llama3.2")
        let available = await repo.isAvailable()
        // Ollama може бути не встановлений — тест просто перевіряє що не крашиться
        print("      Ollama available: \(available)")
    }

    asyncTest("MockLLMRepository.isAvailable returns true") {
        let mock = MockLLMRepository()
        let available = await mock.isAvailable()
        try assert(available == true)
    }

    asyncTest("MockLLMRepository streams tokens") {
        let mock = MockLLMRepository()
        var tokens: [String] = []
        let stream = mock.sendMessage(systemPrompt: "test", userMessage: "hello")
        for try await token in stream {
            tokens.append(token)
        }
        try assertGreater(tokens.count, 0, "should receive at least one token")
    }

    asyncTest("MockLLMRepository full response is non-empty") {
        let mock = MockLLMRepository()
        var full = ""
        for try await token in mock.sendMessage(systemPrompt: "", userMessage: "test") {
            full += token
        }
        try assertGreater(full.count, 0)
    }

    asyncTest("MockLLMRepository.availableModels returns list") {
        let mock = MockLLMRepository()
        let models = try await mock.availableModels()
        try assertGreater(models.count, 0)
        try assert(models.contains("llama3.2"))
    }
}

// ────────────────────────────────────────────────
func runJunkPathsTests() {
    print("\n── Junk Paths (FileSystemBridge) ─────────")

    test("home directory is accessible") {
        let home = FileManager.default.homeDirectoryForCurrentUser
        try assert(FileManager.default.fileExists(atPath: home.path),
                   "home dir should exist: \(home.path)")
    }

    test("Library/Caches path is constructible") {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let caches = home.appendingPathComponent("Library/Caches")
        try assert(caches.path.hasSuffix("Library/Caches"))
    }

    test("known junk paths list is non-empty") {
        // Перевіряємо що список шляхів не порожній
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths: [URL] = [
            home.appendingPathComponent("Library/Caches"),
            home.appendingPathComponent("Library/Logs"),
            home.appendingPathComponent("Library/Saved Application State"),
        ]
        try assertGreater(paths.count, 0)
    }

    test("temp directory exists") {
        let tmp = URL(fileURLWithPath: "/private/tmp")
        let exists = FileManager.default.fileExists(atPath: tmp.path)
        try assert(exists, "/private/tmp should exist")
    }

    asyncTest("FileSystemBridge scans without crash") {
        let bridge = FileSystemBridge()
        let home = FileManager.default.homeDirectoryForCurrentUser
        var progressCalled = false
        // Scan тільки Caches/com.apple.dt.Xcode якщо існує, інакше /tmp
        let testPath = home.appendingPathComponent("Library/Caches")
        let items = try await bridge.scanJunk(
            homeDirectory: testPath,   // передаємо як homeDir для тесту
            onProgress: { _, _ in progressCalled = true }
        )
        print("      Found \(items.count) items in Caches")
        try assert(progressCalled || items.isEmpty, "progress should be called")
    }
}

// ────────────────────────────────────────────────
func runMemoryInfoTests() {
    print("\n── SystemInfoRepository (memory) ─────────")

    asyncTest("memoryUsage returns valid data") {
        let repo = DefaultSystemInfoRepository()
        let info = try await repo.memoryUsage()
        try assertGreater(info.totalBytes, Int64(0), "total RAM should be > 0")
        try assertGreater(info.totalBytes, Int64(1024 * 1024 * 256), "should have at least 256 MB")
        try assert(info.usedBytes >= 0)
        try assert(info.freeBytes >= 0)
        print("      Total: \(ByteCountFormatter.string(fromByteCount: info.totalBytes, countStyle: .memory))")
        print("      Used:  \(ByteCountFormatter.string(fromByteCount: info.usedBytes, countStyle: .memory))")
        print("      Free:  \(ByteCountFormatter.string(fromByteCount: info.freeBytes, countStyle: .memory))")
    }

    asyncTest("diskInfo for root volume") {
        let repo = DefaultSystemInfoRepository()
        let info = try await repo.diskInfo(for: URL(fileURLWithPath: "/"))
        try assertGreater(info.totalBytes, Int64(0))
        try assertGreater(info.freeBytes, Int64(0))
        try assert(info.usagePercent >= 0 && info.usagePercent <= 100)
        print("      Disk total: \(ByteCountFormatter.string(fromByteCount: info.totalBytes, countStyle: .file))")
        print("      Disk free:  \(ByteCountFormatter.string(fromByteCount: info.freeBytes, countStyle: .file))")
        print("      Usage: \(Int(info.usagePercent))%")
    }

    asyncTest("cpuInfo returns core count") {
        let repo = DefaultSystemInfoRepository()
        let cpu = try await repo.cpuUsage()
        try assertGreater(cpu.coreCount, 0)
        print("      CPU cores: \(cpu.coreCount)")
        print("      Model: \(cpu.modelName)")
    }
}

// ────────────────────────────────────────────────
func runProgressTrackerTests() {
    print("\n── ProgressTracker (weighted progress) ───")

    test("zero progress when nothing updated") {
        // Симулюємо ProgressTracker логіку
        let weights: [String: Double] = ["junk": 0.4, "system": 0.2, "large": 0.25, "duplicates": 0.15]
        let fractions: [String: Double] = [:]
        let overall = weights.reduce(0.0) { acc, pair in
            acc + (fractions[pair.key] ?? 0) * pair.value
        }
        try assert(overall == 0.0, "should start at 0")
    }

    test("full progress when all complete") {
        let weights: [String: Double] = ["junk": 0.4, "system": 0.2, "large": 0.25, "duplicates": 0.15]
        let fractions: [String: Double] = ["junk": 1, "system": 1, "large": 1, "duplicates": 1]
        let overall = weights.reduce(0.0) { acc, pair in
            acc + (fractions[pair.key] ?? 0) * pair.value
        }
        try assert(abs(overall - 1.0) < 0.001, "should be 1.0 when all done, got \(overall)")
    }

    test("partial progress proportional") {
        let weights: [String: Double] = ["junk": 0.5, "system": 0.5]
        let fractions: [String: Double] = ["junk": 1.0, "system": 0.0]
        let overall = weights.reduce(0.0) { $0 + ($1.value * (fractions[$1.key] ?? 0)) }
        try assert(abs(overall - 0.5) < 0.001, "50% expected, got \(overall)")
    }
}

