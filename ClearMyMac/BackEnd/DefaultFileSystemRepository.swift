// Repositories.swift
// Конкретні реалізації Repository-протоколів.
// Use Cases залежать від протоколів — вони не знають
// про ці класи напряму (Dependency Injection через конструктор).

import Foundation
import Combine

// MARK: - DefaultFileSystemRepository
final class DefaultFileSystemRepository: FileSystemRepository, @unchecked Sendable {
    
    private let bridge: FileSystemBridge
    
    init(bridge: FileSystemBridge = FileSystemBridge()) {
        self.bridge = bridge
    }
    
    func enumerateFiles(
        at url: URL,
        options: FileEnumerationOptions
    ) async throws -> AsyncThrowingStream<FileItem, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let fm = FileManager.default
                guard let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [
                        .fileSizeKey, .creationDateKey,
                        .contentModificationDateKey, .isRegularFileKey,
                        .isSymbolicLinkKey
                    ],
                    options: options.skipHiddenFiles ? [.skipsHiddenFiles] : []
                ) else {
                    continuation.finish(throwing: AppError.fileReadFailed(path: url.path, underlying: nil))
                    return
                }
                
                for case let fileURL as URL in enumerator {
                    guard let res = try? fileURL.resourceValues(forKeys: [
                        .fileSizeKey, .creationDateKey, .contentModificationDateKey,
                        .isRegularFileKey, .isSymbolicLinkKey
                    ]) else { continue }
                    
                    guard res.isRegularFile == true else { continue }
                    
                    let size = Int64(res.fileSize ?? 0)
                    if let min = options.minimumSize, size < min { continue }
                    
                    let modified = res.contentModificationDate ?? Date()
                    if let cutoff = options.olderThan, modified > cutoff { continue }
                    
                    let item = FileItem(
                        url: fileURL,
                        name: fileURL.lastPathComponent,
                        size: size,
                        createdAt: res.creationDate ?? Date(),
                        modifiedAt: modified,
                        kind: FileKind(pathExtension: fileURL.pathExtension),
                        isSymlink: res.isSymbolicLink ?? false
                    )
                    continuation.yield(item)
                }
                continuation.finish()
            }
        }
    }
    
    func attributes(at url: URL) async throws -> FileAttributes {
        let res = try url.resourceValues(forKeys: [
            .fileSizeKey, .creationDateKey, .contentModificationDateKey, .isDirectoryKey
        ])
        return FileAttributes(
            size: Int64(res.fileSize ?? 0),
            createdAt: res.creationDate ?? Date(),
            modifiedAt: res.contentModificationDate ?? Date(),
            permissions: 0,
            ownerUID: 0,
            isDirectory: res.isDirectory ?? false
        )
    }
    
    func moveToTrash(_ urls: [URL]) async throws -> [URL] {
        try await bridge.moveToTrash(urls)
    }
    
    func delete(_ urls: [URL]) async throws {
        for url in urls {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                throw AppError.fileDeleteFailed(path: url.path, underlying: error)
            }
        }
    }
    
    func directorySize(at url: URL) async throws -> Int64 {
        var total: Int64 = 0
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        
        for case let fileURL as URL in enumerator {
            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
    
    func exists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

// MARK: - DefaultSystemInfoRepository
final class DefaultSystemInfoRepository: SystemInfoRepository, @unchecked Sendable {
    func cpuUsage() async throws -> CPUInfo {
        var logicalCores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.logicalcpu", &logicalCores, &size, nil, 0)
        
        var modelBuffer = [CChar](repeating: 0, count: 256)
        var modelSize = modelBuffer.count
        sysctlbyname("machdep.cpu.brand_string", &modelBuffer, &modelSize, nil, 0)
        let model = String(cString: modelBuffer)
        
        // Перший замір
        let ticks1 = readCPUTicks()
        try await Task.sleep(for: .milliseconds(200))
        // Другий замір через 200ms
        let ticks2 = readCPUTicks()
        
        let deltaUser   = ticks2.user   - ticks1.user
        let deltaSystem = ticks2.system - ticks1.system
        let deltaIdle   = ticks2.idle   - ticks1.idle
        let deltaNice   = ticks2.nice   - ticks1.nice
        let total = deltaUser + deltaSystem + deltaIdle + deltaNice
        
        let usage = total > 0
        ? Double(deltaUser + deltaSystem + deltaNice) / Double(total) * 100.0
        : 0.0
        
        return CPUInfo(
            coreCount: Int(logicalCores),
            usagePercent: usage,
            usagePerCore: [],
            modelName: model.isEmpty ? "Apple Silicon" : model,
            isAppleSilicon: {
                var type: cpu_type_t = 0
                var sz = MemoryLayout<cpu_type_t>.size
                sysctlbyname("hw.cputype", &type, &sz, nil, 0)
                return type == CPU_TYPE_ARM64
            }()
        )
    }
    
    private func readCPUTicks() -> (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        var cpuLoad = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )   
        let kr = withUnsafeMutablePointer(to: &cpuLoad) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return (0, 0, 0, 0) }
        return (
            UInt64(cpuLoad.cpu_ticks.0),  // USER
            UInt64(cpuLoad.cpu_ticks.1),  // SYSTEM
            UInt64(cpuLoad.cpu_ticks.2),  // IDLE
            UInt64(cpuLoad.cpu_ticks.3)   // NICE
        )
        
    }
    
    func memoryUsage() async throws -> MemoryInfo {
        // In real project: calls C++ SystemInfoAnalyzer::memorySnapshot()
        // via a Swift wrapper similar to FileSystemBridge.
        //
        // Temporary implementation using sysctl directly from Swift:
        var size = 0
        sysctlbyname("hw.memsize", nil, &size, nil, 0)
        var totalMem: UInt64 = 0
        sysctlbyname("hw.memsize", &totalMem, &size, nil, 0)
        
        let pageSize = Int64(vm_page_size)
        var vmStat = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        
        let result: kern_return_t = withUnsafeMutablePointer(to: &vmStat) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        
        guard result == KERN_SUCCESS else {
            throw AppError.syscallFailed(call: "host_statistics64", errno: result)
        }
        
        let free     = Int64(vmStat.free_count)     * pageSize
        let active   = Int64(vmStat.active_count)   * pageSize
        let inactive = Int64(vmStat.inactive_count) * pageSize
        let wired    = Int64(vmStat.wire_count)      * pageSize
        let cached   = Int64(vmStat.speculative_count) * pageSize
        let total    = Int64(totalMem)
        let used     = active + wired
        
        return MemoryInfo(
            totalBytes: total,
            usedBytes: used,
            freeBytes: free,
            cachedBytes: cached,
            pressureLevel: .normal   // TODO: read kern.memorystatus_vm_pressure_level
        )
    }
    
    func diskInfo(for volume: URL) async throws -> DiskInfo {
        let attrs = try FileManager.default.attributesOfFileSystem(forPath: volume.path)
        let total = (attrs[.systemSize] as? NSNumber)?.int64Value ?? 0
        let free  = (attrs[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        
        return DiskInfo(
            name: volume.lastPathComponent,
            mountPoint: volume,
            totalBytes: total,
            freeBytes: free,
            usedBytes: total - free,
            fileSystemType: fileSystemType(for: volume),
            smart: nil      // real impl: C++ readSMARTData
        )
    }
    
    func runningProcesses() async throws -> [RunningProcessInfo] {
        // real impl: calls C++ SystemInfoAnalyzer::processSnapshots()
        return []
    }
    
}

func fileSystemType(for url: URL) -> String {
    var stats = statfs()
    
    let result = url.path.withCString {
        statfs($0, &stats)
    }
    
    guard result == 0 else {
        return "unknown"
    }
    
    return withUnsafePointer(to: &stats.f_fstypename) {
        $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSNAMELEN)) {
            String(cString: $0)
        }
    }
}
// MARK: - DefaultScanCacheRepository
final class DefaultScanCacheRepository: ScanCacheRepository, @unchecked Sendable {
    
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    
    init(suiteName: String = "com.macassistant.cache") {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }
    
    func save<T: Codable>(_ result: T, forKey key: String) throws {
        let data = try encoder.encode(result)
        defaults.set(data, forKey: key)
        defaults.set(Date(), forKey: "\(key).date")
    }
    
    func load<T: Codable>(forKey key: String, as type: T.Type) throws -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try decoder.decode(type, from: data)
    }
    
    func invalidate(forKey key: String) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: "\(key).date")
    }
    
    func lastScanDate(forKey key: String) -> Date? {
        defaults.object(forKey: "\(key).date") as? Date
    }
}

