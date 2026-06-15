// ModuleScanViewModel.swift
import Foundation
import Combine

@MainActor
final class ModuleScanViewModel: ObservableObject {
    
    // MARK: - Published
    @Published var phase: ScanPhase          = .idle
    @Published var progress: Double          = 0
    @Published var currentActivity: String   = ""
    @Published var activityLog: [String]     = []
    @Published var errorMessage: String?     = nil
    @Published var result: ScanResultData?   = nil
    @Published var selectedItems: Set<UUID>  = []
    @Published var isCleaning: Bool          = false
    @Published var cleanMessage: String?     = nil
    
    let module: ScanModule
    private var scanTask: Task<Void, Never>?
    
    init(module: ScanModule) {
        self.module = module
    }
    
    // MARK: - Start scan
    func startScan() {
        guard phase != .scanning else { return }
        scanTask?.cancel()
        phase = .scanning; progress = 0; errorMessage = nil
        result = nil; selectedItems = []; cleanMessage = nil
        activityLog = ["\(ts()) Starting \(module.rawValue)…"]
        currentActivity = ""
        
        scanTask = Task {
            do {
                let data = try await runScan()
                if !Task.isCancelled {
                    result = data; phase = .completed; progress = 1.0; addLog("Done ✓")
                }
            } catch is CancellationError {
                phase = .cancelled; addLog("Cancelled.")
            } catch let e as AppError {
                phase = .failed; errorMessage = e.errorDescription
                addLog("Error: \(e.errorDescription ?? "")")
            } catch {
                phase = .failed; errorMessage = error.localizedDescription
                addLog("Error: \(error.localizedDescription)")
            }
            currentActivity = ""
        }
    }
    
    func cancelScan() { scanTask?.cancel(); scanTask = nil }
    
    // MARK: - Clean selected junk files
    func cleanSelected() {
        guard case .junkFiles(let items, _, let currentTrash, let currentTrashSize) = result else { return }
        let toClean = items.filter { selectedItems.contains($0.id) }
        guard !toClean.isEmpty else { return }
        isCleaning = true
        Task {
            let uc = CleanFilesUseCase(
                fileSystemRepo: DefaultFileSystemRepository(),
                cacheRepo: DefaultScanCacheRepository()
            )
            do {
                let out = try await uc.execute(items: toClean, strategy: .moveToTrash) { _ in }
                let freed = ByteCountFormatter.string(fromByteCount: out.freedBytes, countStyle: .file)
                cleanMessage = "✓ Moved \(out.cleanedItems.count) files to Trash (\(freed) freed)"
                if case .junkFiles(let all, _, _, _) = result {
                    let cleaned = Set(out.cleanedItems.map { $0.id })
                    let remaining = all.filter { !cleaned.contains($0.id) }
                    result = .junkFiles(
                        items: remaining,
                        totalSize: remaining.reduce(0) { $0 + $1.size },
                        trashItems: currentTrash,
                        trashSize: currentTrashSize
                    )
                    selectedItems = []
                }
            } catch { cleanMessage = "Error: \(error.localizedDescription)" }
            isCleaning = false
        }
    }
     
    // MARK: - Route to Use Cases
    private func runScan() async throws -> ScanResultData {
        let fsRepo    = DefaultFileSystemRepository()
        let sysRepo   = DefaultSystemInfoRepository()
        let cacheRepo = DefaultScanCacheRepository()
        
        switch module {
            
        case .junkFiles:
            let uc = ScanJunkUseCase(fileSystemRepo: fsRepo, cacheRepo: cacheRepo)
            let out = try await uc.execute(forceRescan: true) { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f * 0.8
                    if !path.isEmpty {
                        self?.currentActivity = path
                        self?.addLog("Scanning \(URL(fileURLWithPath: path).lastPathComponent)")
                    }
                }
            }
            addLog("Found \(out.items.count) junk items -- \(fmt(out.totalSize))")
            addLog("Scanning Trash...")
            progress = 0.9
            let scanner = SmartFileScanner()
            let home = SmartFileScanner.realHomeDirectory()
            let trashItems = scanner.scanTrash(home: home)
            let trashSize = trashItems.reduce(0) { $0 + $1.size }
            addLog("Trash: \(trashItems.count) items -- \(fmt(trashSize))")
            progress = 1.0
            return .junkFiles(items: out.items, totalSize: out.totalSize,
                              trashItems: trashItems, trashSize: trashSize)
            
        case .largeFiles:
            addLog("Starting smart file scan...")
            addLog("Home: \(FileManager.default.homeDirectoryForCurrentUser.path)")
            progress = 0.02
            let smartScanner = SmartFileScanner()
            let scanOutput = await smartScanner.scan(minimumSizeMB: 50) { [weak self] p, path in
                Task { @MainActor in
                    self?.progress = p
                    // Логуємо ВСІ progress повідомлення включно з діагностикою
                    if !path.isEmpty {
                        self?.currentActivity = path
                        self?.addLog(path)
                    }
                }
            }
            addLog("=== RESULTS ===")
            addLog("Large files: \(scanOutput.largeFiles.count) — \(fmt(scanOutput.totalLargeSize))")
            addLog("Developer data: \(scanOutput.developerItems.count) — \(fmt(scanOutput.totalDeveloperSize))")
            addLog("Trash: \(scanOutput.trashItems.count) — \(fmt(scanOutput.totalTrashSize))")
            addLog("Total reclaimable: \(fmt(scanOutput.totalReclaimable))")
            return .largeFiles(output: scanOutput)
        case .duplicates:
            let uc   = ScanDuplicatesUseCase(fileSystemRepo: fsRepo, cacheRepo: cacheRepo)
            let home = SmartFileScanner.realHomeDirectory()
            let out  = try await uc.execute(in: home) { [weak self] f, path in
                Task { @MainActor in self?.progress = f; self?.currentActivity = path }
            }
            addLog("\(out.groupCount) groups — \(fmt(out.totalWastedBytes)) wasted")
            return .duplicates(groups: out.groups, wastedBytes: out.totalWastedBytes)
            
        case .appManager:
            let uc  = ScanAppsUseCase(appRepo: DefaultAppRepository())
            let out = try await uc.execute { [weak self] f in Task { @MainActor in self?.progress = f } }
            addLog("\(out.apps.count) apps — \(fmt(out.totalSizeBytes))")
            return .apps(list: out.apps, totalSize: out.totalSizeBytes)
            
        case .startupItems:
            progress = 0.3; addLog("Reading LaunchAgents…")
            let out = try await ScanStartupItemsUseCase(startupRepo: DefaultStartupRepository()).execute()
            progress = 1.0
            addLog("\(out.allItems.count) items — \(out.enabledCount) enabled")
            return .startupItems(items: out.allItems, enabledCount: out.enabledCount)
            
        case .memory:
            addLog("Reading vm_statistics64…")
            let info = try await sysRepo.memoryUsage()
            progress = 1.0
            addLog("Used \(fmt(info.usedBytes)) of \(fmt(info.totalBytes))")
            return .memory(info: info)
            
        case .diskHealth:
            addLog("Reading volumes…")
            let info = try await sysRepo.diskInfo(for: URL(fileURLWithPath: "/"))
            progress = 1.0
            addLog("Used \(String(format: "%.0f", info.usagePercent))% of \(fmt(info.totalBytes))")
            return .disk(info: info)
            
        case .battery:
            addLog("Reading IOPMPowerSource via IOKit...")
            let service = BatteryService()
            progress = 0.3
            
            let macBook = service.macBookBattery()
            if let m = macBook {
                let health = m.healthPercent.map { String(format: "%.0f", $0) + "%" } ?? "unknown"
                addLog("MacBook battery: health \(health), cycles \(m.cycleCount ?? 0)")
                if let cond = m.condition, cond != "Normal" {
                    addLog("WARNING: \(cond)")
                }
            } else {
                addLog("No internal battery (desktop Mac)")
            }
            
            progress = 0.7
            addLog("Scanning Bluetooth devices...")
            let connected = service.connectedDevices()
            addLog("Connected devices with battery: \(connected.count)")
            for d in connected { addLog("  * \(d.name) (\(d.type.rawValue)): \(d.currentPercent)%") }
            
            progress = 1.0
            return .battery(macBook: macBook, connected: connected)
            
        case .privacy:
            addLog("Checking permissions…")
            let out = try await ScanPrivacyUseCase(privacyRepo: DefaultPrivacyRepository()).execute()
            progress = 1.0
            addLog("FDA: \(out.hasFullDiskAccess ? "granted" : "denied")")
            let s = out.summaries.map { PrivacySummaryItem(permission: $0.permission, status: $0.status) }
            return .privacy(summaries: s, hasFullDiskAccess: out.hasFullDiskAccess)
            
        case .security:
            addLog("Checking FileVault, Gatekeeper, SIP, Firewall...")
            progress = 0.1
            // All checks run in parallel with timeouts — no hanging
            let r = await SecurityChecker().runCheck()
            progress = 1.0
            addLog("FileVault: \(r.fileVaultEnabled ? "ON" : "OFF")")
            addLog("Gatekeeper: \(r.gatekeeperEnabled ? "ON" : "OFF")")
            addLog("SIP: \(r.sipEnabled ? "enabled" : "disabled")")
            addLog("Firewall: \(r.firewallEnabled ? "ON" : "OFF")")
            addLog("Auto Update: \(r.autoUpdateEnabled ? "ON" : "OFF")")
            addLog("Score: \(r.securityScore)/100")
            return .security(result: r)
            
        case .network:
            let mon = NetworkMonitor()
            addLog("Reading network interfaces...")
            progress = 0.1
            let scan = await mon.fullScan()
            progress = 0.7
            addLog("Connected: \(scan.isConnected ? "Yes" : "No") via \(scan.primaryInterface)")
            
            for iface in scan.interfaces.prefix(5) {
                let ip   = iface.ipv4 ?? iface.ipv6 ?? "no IP"
                let recv = ByteCountFormatter.string(fromByteCount: iface.bytesReceived, countStyle: .file)
                let sent = ByteCountFormatter.string(fromByteCount: iface.bytesSent,     countStyle: .file)
                addLog("  \(iface.name) (\(iface.displayName)): \(ip) | down \(recv) up \(sent)")
            }
            if let wifi = scan.wifi {
                addLog("Wi-Fi SSID: \(wifi.ssid) | \(wifi.rssi) dBm (\(wifi.signalQuality)) ch \(wifi.channel)")
            }
            addLog("DNS servers: \(scan.dns.servers.prefix(3).joined(separator: ", "))")
            addLog("DNS check: \(scan.dns.resolvedOK ? "OK" : "failed")")
            if let ms = scan.dns.latencyMs { addLog("  Latency: \(String(format: "%.0f", ms)) ms") }
            addLog("Speed: down \(scan.speed.downloadFormatted) | up \(scan.speed.uploadFormatted)")
            addLog("Active TCP connections: \(scan.activeConnectionCount)")
            progress = 1.0
            return .network(scan: scan)
            

        case .emailAttachments:
            addLog("Scanning Mail attachments...")
            let out = try await EmailAttachmentsUseCase().execute { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f
                    if !path.isEmpty { self?.currentActivity = path }
                }
            }
            addLog("\(out.attachments.count) attachments — \(fmt(out.totalSize))")
            if out.duplicatesSize > 0 { addLog("Also in Downloads: \(fmt(out.duplicatesSize))") }
            return .emailAttachments(attachments: out.attachments,
                                     totalSize: out.totalSize,
                                     duplicatesSize: out.duplicatesSize)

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
            if out.oldBackupsSize > 0 { addLog("Old backups: \(fmt(out.oldBackupsSize))") }
            return .iosBackups(backups: out.backups, totalSize: out.totalSize, oldSize: out.oldBackupsSize)

        case .xcodeloat:
            addLog("Scanning Xcode bloat...")
            let out = try await XcodeBloatUseCase().execute { [weak self] f, path in
                Task { @MainActor in
                    self?.progress = f
                    if !path.isEmpty { self?.currentActivity = path }
                }
            }
            addLog("Total: \(fmt(out.totalSize)) — Safe to delete: \(fmt(out.safeToDeleteSize))")
            return .xcodeBloat(items: out.items, totalSize: out.totalSize, safeSize: out.safeToDeleteSize)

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
            return .timeMachine(output: out)

        case .bootTime:
            addLog("Analyzing boot time...")
            progress = 0.1
            let out = try await BootTimeUseCase().execute { [weak self] f, path in
                Task { @MainActor in self?.progress = f; if !path.isEmpty { self?.currentActivity = path } }
            }
            addLog("Boot time: \(out.totalFormatted)")
            addLog("Slow items: \(out.slowItems.count)")
            return .bootTime(output: out)

        case .energy:
            addLog("Reading energy data...")
            progress = 0.1
            let out = try await EnergyUseCase().execute { [weak self] f, path in
                Task { @MainActor in self?.progress = f; if !path.isEmpty { self?.currentActivity = path } }
            }
            addLog("Top energy apps: \(out.topEnergyApps.count)")
            addLog("Wake events last week: \(out.totalWakesLastWeek)")
            return .energy(output: out)

        case .suspiciousProcs:
            addLog("Scanning processes...")
            progress = 0.05
            let out = try await SuspiciousProcessUseCase().execute { [weak self] f, path in
                Task { @MainActor in self?.progress = f; if !path.isEmpty { self?.currentActivity = path } }
            }
            addLog("Scanned \(out.totalScanned) processes")
            addLog("Flagged: \(out.processes.count) — Unsigned: \(out.unsignedCount)")
            return .suspiciousProcesses(output: out)

        case .loginItemsAudit:
            addLog("Auditing login items...")
            progress = 0.1
            let audits = try await LoginItemsAuditUseCase().execute { [weak self] f, path in
                Task { @MainActor in self?.progress = f; if !path.isEmpty { self?.currentActivity = path } }
            }
            let highRisk = audits.filter { $0.riskLevel == .high }.count
            addLog("\(audits.count) items — \(highRisk) high risk")
            return .loginItemsAudit(audits: audits)

        case .openPorts:
            addLog("Scanning open ports...")
            progress = 0.1
            let out = try await OpenPortsUseCase().execute { [weak self] f, path in
                Task { @MainActor in self?.progress = f; if !path.isEmpty { self?.currentActivity = path } }
            }
            addLog("Listening: \(out.listeningCount) — Established: \(out.establishedCount)")
            addLog("Suspicious: \(out.suspiciousPorts.count)")
            return .openPorts(output: out)

        case .diskIO:
            addLog("Sampling disk I/O (2 samples, 2s apart)...")
            progress = 0.1
            let out = try await DiskIOUseCase().execute { [weak self] f, path in
                Task { @MainActor in self?.progress = f; if !path.isEmpty { self?.currentActivity = path } }
            }
            addLog("Active processes: \(out.processes.count)")
            addLog("Read: \(out.totalReadFormatted) Write: \(out.totalWriteFormatted)")
            return .diskIO(output: out)

        case .assistant:
            addLog("Checking Ollama…")
            let llm = OllamaLLMRepository(); progress = 0.5
            let available = await llm.isAvailable()
            let models    = (try? await llm.availableModels()) ?? []
            progress = 1.0; addLog(available ? "Ready ✓" : "Not running")
            return .assistant(available: available, models: models)
        }
    }
    
    // MARK: - Helpers
    func addLog(_ msg: String) { activityLog.append("\(ts()) \(msg)") }
    private func ts() -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return "[\(f.string(from: Date()))]"
    }
    private func fmt(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
}
