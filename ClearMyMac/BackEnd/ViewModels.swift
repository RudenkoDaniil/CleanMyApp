// ViewModels.swift
// MVVM: ViewModel-шар — між View і Use Cases/Coordinator.
// Кожен ViewModel відповідає за один екран.
// Логіка трансформації даних для UI живе тут, не у View.

import Foundation
import Combine
import SwiftUI

// MARK: - DashboardViewModel
// Головний екран — огляд системи і точка запуску сканування.
@MainActor
final class DashboardViewModel: ObservableObject {

    // MARK: Published
    @Published var memoryPercent: Double   = 0
    @Published var diskUsedPercent: Double = 0
    @Published var batteryPercent: Double  = 0
    @Published var hasBattery: Bool        = false
    @Published var totalJunkSize: String   = "—"
    @Published var lastScanDate: String    = "Never scanned"
    @Published var isMonitoring: Bool      = false
    @Published var cpuPercent: Double      = 0

    // MARK: Dependencies
    private let coordinator: AnalyzerCoordinator
    private let monitorUseCase: MonitorSystemUseCase
    private var monitoringTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init(coordinator: AnalyzerCoordinator, monitorUseCase: MonitorSystemUseCase) {
        self.coordinator   = coordinator
        self.monitorUseCase = monitorUseCase
        bindCoordinator()
    }

    // MARK: - Intent
    func startScan() {
        coordinator.startFullScan()
    }

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        monitoringTask = Task {
            for await snapshot in monitorUseCase.startMonitoring(interval: 2.0) {
                guard !Task.isCancelled else { break }
                self.memoryPercent = snapshot.memory.usagePercent
                self.cpuPercent    = snapshot.cpu.usagePercent
                self.diskUsedPercent = snapshot.disk?.usagePercent ?? 0
                
                /*if let battery = snapshot.battery {
                    self.hasBattery     = true
                    self.batteryPercent = Double(battery.currentCapacity) / Double(max(1, battery.maximumCapacity)) * 100
                }
                 */
            }
            self.isMonitoring = false
        }
    }

    func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
        isMonitoring = false
    }

    // MARK: - Private
    private func bindCoordinator() {
        coordinator.$result
            .compactMap { $0 }
            .sink { [weak self] result in
                self?.totalJunkSize = ByteCountFormatter.string(
                    fromByteCount: result.totalReclaimableBytes,
                    countStyle: .file
                )
                self?.lastScanDate = result.scanStartedAt.formatted(date: .abbreviated, time: .shortened)
            }
            .store(in: &cancellables)
    }
}

// MARK: - ScannerViewModel
// Екран сканування — прогрес і результати.
@MainActor
final class ScannerViewModel: ObservableObject {

    // MARK: Published
    @Published var phase: ScanPhase         = .idle
    @Published var progress: Double         = 0
    @Published var currentActivity: String  = ""
    @Published var junkItems: [FileItem]    = []
    @Published var largeItems: [FileItem]   = []
    @Published var selectedItems: Set<UUID> = []
    @Published var error: AppError?
    @Published var showDeleteConfirmation: Bool = false

    // Відображальні рядки
    @Published var junkSizeFormatted: String = "—"
    @Published var selectedSizeFormatted: String = "—"
    @Published var itemCountText: String = ""

    // MARK: Dependencies
    private let coordinator: AnalyzerCoordinator
    private var cancellables = Set<AnyCancellable>()

    init(coordinator: AnalyzerCoordinator) {
        self.coordinator = coordinator
        bindCoordinator()
    }

    // MARK: - Computed
    var canClean: Bool { !selectedItems.isEmpty && phase == .completed }
    var isScanning: Bool { phase == .scanning || phase == .processing }

    var selectedFileItems: [FileItem] {
        junkItems.filter { selectedItems.contains($0.id) }
    }

    // MARK: - Intents (дії користувача)
    func startScan() {
        coordinator.startFullScan(forceRescan: true)
    }

    func cancelScan() {
        coordinator.cancelScan()
    }

    func selectAll() {
        selectedItems = Set(junkItems.map(\.id))
        updateSelectedSize()
    }

    func deselectAll() {
        selectedItems.removeAll()
        updateSelectedSize()
    }

    func toggleSelection(for item: FileItem) {
        if selectedItems.contains(item.id) {
            selectedItems.remove(item.id)
        } else {
            selectedItems.insert(item.id)
        }
        updateSelectedSize()
    }

    func requestClean(strategy: CleanFilesUseCase.CleanStrategy = .moveToTrash) {
        guard canClean else { return }
        showDeleteConfirmation = true
    }

    func confirmClean(strategy: CleanFilesUseCase.CleanStrategy) {
        showDeleteConfirmation = false
        Task {
            await coordinator.clean(items: selectedFileItems, strategy: strategy)
            selectedItems.removeAll()
        }
    }

    // MARK: - Private
    private func bindCoordinator() {
        coordinator.$phase
            .assign(to: &$phase)

        coordinator.$overallProgress
            .assign(to: &$progress)

        coordinator.$currentActivity
            .assign(to: &$currentActivity)

        coordinator.$error
            .assign(to: &$error)

        coordinator.$result
            .compactMap { $0 }
            .sink { [weak self] result in
                guard let self else { return }
                self.junkItems  = result.junkFiles
                self.largeItems = result.largeFiles
                self.junkSizeFormatted = ByteCountFormatter.string(
                    fromByteCount: result.junkTotalSize,
                    countStyle: .file
                )
                self.itemCountText = "\(result.junkFiles.count) items found"
            }
            .store(in: &cancellables)
    }

    private func updateSelectedSize() {
        let total = selectedFileItems.reduce(0) { $0 + $1.size }
        selectedSizeFormatted = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }
}

// MARK: - AssistantViewModel
// Екран AI-асистента — чат з локальним LLM.
// AssistantViewModel.swift

import Foundation
import SwiftUI
import Darwin

// MARK: - MacSystemInfo

private struct MacSystemInfo {
    let macModel: String
    let macOSVersion: String
    let cpuType: String
    let totalRAM: String
    let hostname: String

    static func current() -> MacSystemInfo {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        let macModel = String(cString: model)

        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osVersion = "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"

        size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var cpu = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &cpu, &size, nil, 0)
        let cpuString = String(cString: cpu)
        let cpuType = cpuString.isEmpty ? "Apple Silicon" : cpuString

        let totalRAM = ByteCountFormatter.string(
            fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory),
            countStyle: .memory
        )
        let hostname = Host.current().localizedName ?? "Mac"

        return MacSystemInfo(
            macModel: macModel,
            macOSVersion: osVersion,
            cpuType: cpuType,
            totalRAM: totalRAM,
            hostname: hostname
        )
    }
}

// MARK: - AssistantViewModel

@MainActor
final class AssistantViewModel: ObservableObject {

    @Published var messages: [ChatMessage] = []
    @Published var inputText: String        = ""
    @Published var isGenerating: Bool       = false
    @Published var isOllamaAvailable: Bool  = false
    @Published var modelName: String        = "llama3.2"
    @Published var error: String?
    @Published var showOnboarding: Bool     = false
    @Published var isCheckingOllama: Bool   = false

    private let llmRepo: any LLMRepository
    private let coordinator: AnalyzerCoordinator
    let installer = OllamaInstaller(modelName: "llama3.2")

    init(llmRepo: any LLMRepository, coordinator: AnalyzerCoordinator) {
        self.llmRepo     = llmRepo
        self.coordinator = coordinator
    }

    // MARK: - Check availability

    func checkAvailability() async {
        isCheckingOllama = true
        isOllamaAvailable = await llmRepo.isAvailable()
        isCheckingOllama = false
        if !isOllamaAvailable {
            showOnboarding = true
        }
    }

    func onboardingCompleted() {
        showOnboarding = false
        Task { await checkAvailability() }
    }

    // MARK: - Send message

    func sendMessage() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating else { return }

        inputText = ""
        messages.append(ChatMessage(role: .user, content: text))
        messages.append(ChatMessage(role: .assistant, content: ""))
        let assistantIndex = messages.count - 1

        isGenerating = true
        error = nil

        Task {
            let systemPrompt = buildSystemPrompt()
            var fullContent = ""
            do {
                let stream = llmRepo.sendMessage(systemPrompt: systemPrompt, userMessage: text)
                for try await token in stream {
                    fullContent += token
                    messages[assistantIndex] = ChatMessage(role: .assistant, content: fullContent)
                }
            } catch let err as AppError {
                error = err.errorDescription
                messages[assistantIndex] = ChatMessage(
                    role: .assistant,
                    content: "⚠️ \(err.errorDescription ?? "Unknown error")"
                )
            } catch {
                self.error = error.localizedDescription
            }
            isGenerating = false
        }
    }

    // MARK: - System Prompt

    private func buildSystemPrompt() -> String {
        let sysInfo = MacSystemInfo.current()

        // Визначаємо мову інтерфейсу
        let langCode = Locale.current.language.languageCode?.identifier ?? "en"
        let langName: String = {
            switch langCode {
            case "uk": return "Ukrainian"
            case "ru": return "Russian"
            case "de": return "German"
            case "fr": return "French"
            case "es": return "Spanish"
            case "pl": return "Polish"
            case "it": return "Italian"
            case "pt": return "Portuguese"
            case "zh": return "Chinese"
            case "ja": return "Japanese"
            case "ko": return "Korean"
            default:   return "English"
            }
        }()

        var prompt = """
        You are ClearMyMac Assistant — an AI assistant built into the ClearMyMac app, \
        a Mac system cleaner and optimizer.

        CRITICAL RULES:
        1. ALWAYS respond in \(langName). No exceptions, even if the user writes in another language.
        2. You are a Mac system expert. Focus on: disk cleanup, performance, large files, \
        duplicate files, apps, startup items, memory, storage optimization.
        3. Be concise and practical. Give specific, actionable advice based on the scan data below.
        4. Never ask for serial numbers, passwords, or Apple ID.
        5. If asked about unrelated topics, briefly answer and redirect to Mac optimization help.
        6. When referencing file sizes, always use the data from the scan results provided below.

        USER'S MAC:
        - Name: \(sysInfo.hostname)
        - Model: \(sysInfo.macModel)
        - System: \(sysInfo.macOSVersion)
        - CPU: \(sysInfo.cpuType)
        - RAM: \(sysInfo.totalRAM)
        """

        if let result = coordinator.result {
            prompt += "\n\nSCAN RESULTS (from latest scan):"

            if result.junkTotalSize > 0 {
                prompt += "\n- Junk files: \(result.junkFiles.count) items, \(fmt(result.junkTotalSize)) total"
            }
            if !result.largeFiles.isEmpty {
                prompt += "\n- Large files: \(result.largeFiles.count) files, \(fmt(result.largeFilesTotalSize)) total"
                let top = result.largeFiles.prefix(5)
                    .map { "  • \($0.name) (\(fmt($0.size ?? 0)))" }
                    .joined(separator: "\n")
                prompt += "\n  Largest files:\n\(top)"
            }
            if !result.duplicateGroups.isEmpty {
                prompt += "\n- Duplicates: \(result.duplicateGroups.count) groups, \(fmt(result.duplicatesTotalSize)) wasted"
            }
            if let mem = result.memoryInfo {
                let usedRAM = fmt(Int64(Double(mem.totalBytes) * mem.usagePercent / 100))
                prompt += "\n- RAM: \(usedRAM) used of \(fmt(mem.totalBytes)) (\(Int(mem.usagePercent))%)"
            }
            if let disk = result.diskInfo {
                let free = disk.totalBytes - disk.usedBytes
                prompt += "\n- Disk: \(fmt(free)) free of \(fmt(disk.totalBytes)) (\(Int(disk.usagePercent))% used)"
            }
            if result.totalReclaimableBytes > 0 {
                prompt += "\n\nTOTAL RECLAIMABLE: \(fmt(result.totalReclaimableBytes))"
            }
        } else {
            prompt += "\n\nNO SCAN DATA YET. Encourage the user to run a scan first for personalized recommendations."
        }

        let dateStr = DateFormatter.localizedString(from: Date(), dateStyle: .medium, timeStyle: .none)
        prompt += "\n\nDate: \(dateStr)"

        return prompt
    }

    private func fmt(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - ChatMessage

struct ChatMessage: Identifiable, Equatable {
    enum Role { case user, assistant }
    let id = UUID()
    let role: Role
    var content: String
    let timestamp = Date()
}
