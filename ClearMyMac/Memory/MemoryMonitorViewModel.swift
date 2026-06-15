// MemoryResultView.swift
// Real-time memory monitor з top processes, leak detector і disk I/O.

import SwiftUI
import Darwin

// MARK: - ProcessMemoryInfo

struct ProcessMemoryInfo: Identifiable {
    let id: Int32
    let name: String
    let memoryBytes: Int64
    var memoryFormatted: String {
        ByteCountFormatter.string(fromByteCount: memoryBytes, countStyle: .memory)
    }
}

// MARK: - MemoryLeakEntry

struct MemoryLeakEntry: Identifiable {
    let id: Int32  // pid
    let name: String
    let growthBytes: Int64      // скільки виросло за сесію
    let currentBytes: Int64
    let samples: [Int64]        // історія замірів для графіка
    var growthFormatted: String {
        "+" + ByteCountFormatter.string(fromByteCount: growthBytes, countStyle: .memory)
    }
    var currentFormatted: String {
        ByteCountFormatter.string(fromByteCount: currentBytes, countStyle: .memory)
    }
}

// MARK: - DiskIOEntry

struct DiskIOEntry: Identifiable {
    let id: Int32  // pid
    let name: String
    let readPerSec: Int64
    let writePerSec: Int64
    var readFormatted:  String { fmt(readPerSec)  + "/s" }
    var writeFormatted: String { fmt(writePerSec) + "/s" }
    private func fmt(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
}

// MARK: - MemoryMonitorViewModel

@MainActor
final class MemoryMonitorViewModel: ObservableObject {
    @Published var info: MemoryInfo
    @Published var topProcesses: [ProcessMemoryInfo] = []
    @Published var swapUsed:        Int64 = 0
    @Published var swapTotal:       Int64 = 0
    @Published var wiredBytes:      Int64 = 0
    @Published var activeBytes:     Int64 = 0
    @Published var inactiveBytes:   Int64 = 0
    @Published var compressedBytes: Int64 = 0

    // Memory Leak Detector
    @Published var memoryLeaks: [MemoryLeakEntry] = []

    // Disk I/O
    @Published var diskIOProcesses: [DiskIOEntry] = []
    @Published var totalDiskRead:  Int64 = 0
    @Published var totalDiskWrite: Int64 = 0

    // Sampling history for leak detection: pid → [samples]
    // Зберігаємо до 30 замірів (1 хв)
    private(set) var memorySamples: [Int32: [Int64]] = [:]
    private var prevIOSamples:  [Int32: (read: Int64, write: Int64)] = [:]

    private var monitorTask: Task<Void, Never>?
    private let sysInfoRepo: any SystemInfoRepository

    init(initial: MemoryInfo, sysInfoRepo: any SystemInfoRepository) {
        self.info = initial
        self.sysInfoRepo = sysInfoRepo
    }

    func startMonitoring() {
        monitorTask = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopMonitoring() {
        monitorTask?.cancel()
    }

    // MARK: - Refresh

    private func refresh() async {
        // Memory stats
        let pageSize = Int64(vm_page_size)
        var vmStat = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &vmStat) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            var totalMem: UInt64 = 0
            var sz = MemoryLayout<UInt64>.size
            sysctlbyname("hw.memsize", &totalMem, &sz, nil, 0)

            activeBytes     = Int64(vmStat.active_count)          * pageSize
            inactiveBytes   = Int64(vmStat.inactive_count)        * pageSize
            wiredBytes      = Int64(vmStat.wire_count)            * pageSize
            compressedBytes = Int64(vmStat.compressor_page_count) * pageSize
            let freeBytes   = Int64(vmStat.free_count)            * pageSize
            let cachedBytes = Int64(vmStat.speculative_count)     * pageSize
            let usedBytes   = activeBytes + wiredBytes + compressedBytes

            info = MemoryInfo(
                totalBytes:    Int64(totalMem),
                usedBytes:     usedBytes,
                freeBytes:     freeBytes,
                cachedBytes:   cachedBytes,
                pressureLevel: pressureFromVM(vmStat)
            )
        }

        // Swap
        var xsw = xsw_usage()
        var xswSz = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &xsw, &xswSz, nil, 0)
        swapUsed  = Int64(xsw.xsu_used)
        swapTotal = Int64(xsw.xsu_total)

        // Processes: memory + disk I/O в одному проході
        let snapshot = await Task.detached(priority: .background) {
            await Self.snapshotProcesses()
        }.value

        // Top memory processes
        topProcesses = Array(
            snapshot
                .sorted { $0.mem > $1.mem }
                .prefix(10)
                .filter { $0.mem > 10_000_000 }
                .map { ProcessMemoryInfo(id: $0.pid, name: $0.name, memoryBytes: $0.mem) }
        )

        // Memory leak detection — оновлюємо samples
        for proc in snapshot where proc.mem > 20_000_000 {
            var history = memorySamples[proc.pid, default: []]
            history.append(proc.mem)
            if history.count > 30 { history.removeFirst() }
            memorySamples[proc.pid] = history
        }
        // Прибираємо процеси яких більше немає
        let activePIDs = Set(snapshot.map { $0.pid })
        memorySamples = memorySamples.filter { activePIDs.contains($0.key) }

        // Визначаємо лікуючі — стабільне зростання >= 5 замірів
        memoryLeaks = detectLeaks(snapshot: snapshot)

        // Disk I/O delta
        var ioEntries: [DiskIOEntry] = []
        for proc in snapshot {
            guard proc.ioRead > 0 || proc.ioWrite > 0 else { continue }
            if let prev = prevIOSamples[proc.pid] {
                let readDelta  = max(0, proc.ioRead  - prev.read)  / 2
                let writeDelta = max(0, proc.ioWrite - prev.write) / 2
                if readDelta > 0 || writeDelta > 0 {
                    ioEntries.append(DiskIOEntry(
                        id: proc.pid, name: proc.name,
                        readPerSec: readDelta, writePerSec: writeDelta
                    ))
                }
            }
            prevIOSamples[proc.pid] = (read: proc.ioRead, write: proc.ioWrite)
        }

        let sorted = ioEntries.sorted { ($0.readPerSec + $0.writePerSec) > ($1.readPerSec + $1.writePerSec) }
        diskIOProcesses = Array(sorted.prefix(10))
        totalDiskRead  = diskIOProcesses.reduce(0) { $0 + $1.readPerSec }
        totalDiskWrite = diskIOProcesses.reduce(0) { $0 + $1.writePerSec }
    }

    // MARK: - Leak detection

    private func detectLeaks(snapshot: [ProcSnapshot]) -> [MemoryLeakEntry] {
        var leaks: [MemoryLeakEntry] = []
        for (pid, samples) in memorySamples {
            guard samples.count >= 6 else { continue }
            guard let proc = snapshot.first(where: { $0.pid == pid }) else { continue }

            // Рахуємо скільки разів пам'ять росла послідовно
            var growthCount = 0
            for i in 1..<samples.count {
                if samples[i] > samples[i-1] { growthCount += 1 }
            }

            // Якщо > 70% замірів показують зростання — підозра на leak
            let growthRatio = Double(growthCount) / Double(samples.count - 1)
            guard growthRatio > 0.7 else { continue }

            let growth = (samples.last ?? 0) - (samples.first ?? 0)
            guard growth > 10_000_000 else { continue } // мінімум 10MB росту

            leaks.append(MemoryLeakEntry(
                id: pid,
                name: proc.name,
                growthBytes: growth,
                currentBytes: proc.mem,
                samples: samples
            ))
        }
        return leaks.sorted { $0.growthBytes > $1.growthBytes }
    }

    // MARK: - Process snapshot

    struct ProcSnapshot {
        let pid: Int32
        let name: String
        let mem: Int64
        let ioRead: Int64
        let ioWrite: Int64
    }

    static func snapshotProcesses() -> [ProcSnapshot] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        sysctl(&mib, 4, nil, &size, nil, 0)
        guard size > 0 else { return [] }

        let count = size / MemoryLayout<kinfo_proc>.size
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
        sysctl(&mib, 4, &procs, &size, nil, 0)

        var result: [ProcSnapshot] = []
        let actualCount = size / MemoryLayout<kinfo_proc>.size

        for i in 0..<actualCount {
            let pid = procs[i].kp_proc.p_pid
            guard pid > 1 else { continue }

            let name = withUnsafeBytes(of: procs[i].kp_proc.p_comm) { ptr in
                String(cString: ptr.bindMemory(to: CChar.self).baseAddress!)
            }
            guard !name.isEmpty else { continue }

            var taskInfo = proc_taskinfo()
            let ret = proc_pidinfo(pid, 4, 0, &taskInfo, Int32(MemoryLayout<proc_taskinfo>.size))
            guard ret > 0 else { continue }

            let mem = Int64(taskInfo.pti_resident_size)

            // Disk I/O via rusage in kinfo_proc
            let ioRead:  Int64
            let ioWrite: Int64
            if let ru = procs[i].kp_proc.p_ru {
                ioRead  = Int64(ru.pointee.ru_inblock) * 512
                ioWrite = Int64(ru.pointee.ru_oublock) * 512
            } else {
                ioRead = 0; ioWrite = 0
            }

            result.append(ProcSnapshot(pid: pid, name: name, mem: mem, ioRead: ioRead, ioWrite: ioWrite))
        }
        return result
    }

    // Для сумісності зі старим кодом
    static func fetchTopProcesses() -> [ProcessMemoryInfo] {
        snapshotProcesses()
            .filter { $0.mem > 10_000_000 }
            .sorted { $0.mem > $1.mem }
            .prefix(10)
            .map { ProcessMemoryInfo(id: $0.pid, name: $0.name, memoryBytes: $0.mem) }
    }

    private func pressureFromVM(_ vm: vm_statistics64) -> MemoryPressure {
        let total = Double(vm.active_count + vm.wire_count +
            vm.compressor_page_count + vm.free_count)
        guard total > 0 else { return .normal }
        let pressure = Double(vm.compressor_page_count) / total
        if pressure > 0.3 { return .critical }
        if pressure > 0.15 { return .warning }
        return .normal
    }
}

// MARK: - MemoryResultView

struct MemoryResultView: View {
    let info: MemoryInfo
    @EnvironmentObject private var container: DIContainer
    @StateObject private var vm: MemoryMonitorViewModel
    @State private var selectedTab = 0

    init(info: MemoryInfo) {
        self.info = info
        self._vm = StateObject(wrappedValue: MemoryMonitorViewModel(
            initial: info,
            sysInfoRepo: DefaultSystemInfoRepository()
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            // Tab picker
            Picker("", selection: $selectedTab) {
                Text("Memory").tag(0)
                Text("Leak Detector").tag(1)
                Text("Disk I/O").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider()

            switch selectedTab {
            case 1: leakDetectorView
            case 2: diskIOView
            default: memoryView
            }
        }
        .onAppear { vm.startMonitoring() }
        .onDisappear { vm.stopMonitoring() }
    }

    // MARK: - Memory Tab (існуючий вміст)

    private var memoryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Memory Usage").font(.headline)
                    Spacer()
                    HStack(spacing: 4) {
                        Circle().fill(.green).frame(width: 6, height: 6)
                        Text("Live").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 16)

                HStack(alignment: .center, spacing: 24) {
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 18)
                        Circle()
                            .trim(from: 0, to: wiredFraction)
                            .stroke(Color.purple, style: StrokeStyle(lineWidth: 18, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                        Circle()
                            .trim(from: wiredFraction, to: wiredFraction + activeFraction)
                            .stroke(Color.teal, style: StrokeStyle(lineWidth: 18, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                        Circle()
                            .trim(from: wiredFraction + activeFraction,
                                  to: wiredFraction + activeFraction + compressedFraction)
                            .stroke(Color.orange, style: StrokeStyle(lineWidth: 18, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 2) {
                            Text(String(format: "%.0f%%", vm.info.usagePercent))
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .contentTransition(.numericText())
                            Text("Used").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 150, height: 150)
                    .animation(.easeInOut(duration: 0.5), value: vm.info.usagePercent)

                    VStack(alignment: .leading, spacing: 8) {
                        legendItem("Wired",      color: .purple, bytes: vm.wiredBytes,      subtitle: "Kernel & drivers")
                        legendItem("Active",     color: .teal,   bytes: vm.activeBytes,     subtitle: "In use by apps")
                        legendItem("Compressed", color: .orange, bytes: vm.compressedBytes, subtitle: "Compressed in RAM")
                        legendItem("Inactive",   color: .secondary, bytes: vm.inactiveBytes, subtitle: "Cached, reclaimable")
                        legendItem("Free",       color: .green,  bytes: vm.info.freeBytes,  subtitle: "Available now")
                    }
                }
                .padding(.horizontal, 16)

                VStack(spacing: 0) {
                    memRow("Total RAM", fmt(vm.info.totalBytes), .primary, icon: "memorychip")
                    Divider().padding(.leading, 44)
                    memRow("Memory Pressure", vm.info.pressureLevel.rawValue.capitalized,
                           pressureColor, icon: "gauge.medium")
                    Divider().padding(.leading, 44)
                    memRow("Swap Used", fmt(vm.swapUsed),
                           vm.swapUsed > 1_000_000_000 ? .orange : .secondary,
                           icon: "arrow.2.squarepath",
                           subtitle: vm.swapTotal > 0 ? "of \(fmt(vm.swapTotal))" : nil)
                }
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                .padding(.horizontal, 16)

                if !vm.topProcesses.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("TOP MEMORY CONSUMERS")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary).tracking(0.8)
                            .padding(.horizontal, 16)
                        VStack(spacing: 0) {
                            ForEach(Array(vm.topProcesses.enumerated()), id: \.element.id) { idx, proc in
                                if idx > 0 { Divider().padding(.leading, 44) }
                                processRow(proc, rank: idx + 1)
                            }
                        }
                        .background(Color(NSColor.controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                        .padding(.horizontal, 16)
                    }
                }

                if let rec = recommendation {
                    HStack(spacing: 10) {
                        Image(systemName: rec.icon).foregroundStyle(rec.color)
                        Text(rec.text).font(.caption).foregroundStyle(rec.color.opacity(0.9))
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(rec.color.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
                }

                Spacer(minLength: 20)
            }
        }
    }

    // MARK: - Leak Detector Tab

    private var leakDetectorView: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                leakStat("Monitoring", "\(vm.memorySamples.count) procs",
                         icon: "eye", color: .blue)
                leakStat("Suspects", "\(vm.memoryLeaks.count)",
                         icon: "exclamationmark.triangle", color: vm.memoryLeaks.isEmpty ? .green : .orange)
                leakStat("Sample window", "~\(vm.memorySamples.values.first?.count ?? 0 * 2)s",
                         icon: "clock", color: .secondary)
            }
            .padding(16)

            HStack(spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(.blue).font(.system(size: 12))
                Text("Processes with consistently growing memory usage over time are flagged as potential leaks.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.bottom, 8)

            Divider()

            if vm.memoryLeaks.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 40)).foregroundStyle(.green)
                    Text("No memory leaks detected")
                        .font(.title3.weight(.medium))
                    Text("Keep this view open for a few minutes\nto build up enough samples for detection.")
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(vm.memoryLeaks) { leak in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.orange.opacity(0.12))
                                .frame(width: 36, height: 36)
                            Image(systemName: "memorychip")
                                .foregroundStyle(.orange)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(leak.name)
                                .font(.system(size: 13, weight: .medium))
                            Text("Current: \(leak.currentFormatted)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(leak.growthFormatted)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text("growth")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        // Mini sparkline
                        LeakSparkline(samples: leak.samples)
                            .frame(width: 60, height: 24)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: - Disk I/O Tab

    private var diskIOView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                leakStat("Total Read",
                         ByteCountFormatter.string(fromByteCount: vm.totalDiskRead, countStyle: .file) + "/s",
                         icon: "arrow.down.circle", color: .blue)
                leakStat("Total Write",
                         ByteCountFormatter.string(fromByteCount: vm.totalDiskWrite, countStyle: .file) + "/s",
                         icon: "arrow.up.circle", color: .orange)
                leakStat("Active", "\(vm.diskIOProcesses.count) procs",
                         icon: "square.stack.3d.up", color: .secondary)
            }
            .padding(16)

            Divider()

            if vm.diskIOProcesses.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "internaldrive")
                        .font(.system(size: 40)).foregroundStyle(.secondary)
                    Text("No significant disk activity")
                        .font(.title3.weight(.medium)).foregroundStyle(.secondary)
                    Text("Processes with active disk I/O will appear here.")
                        .font(.caption).foregroundStyle(.tertiary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(vm.diskIOProcesses) { entry in
                    HStack(spacing: 12) {
                        Image(systemName: appIcon(for: entry.name))
                            .foregroundStyle(.secondary).frame(width: 20)

                        Text(entry.name)
                            .font(.system(size: 13, weight: .medium))

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 9)).foregroundStyle(.blue)
                                Text(entry.readFormatted)
                                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.blue)
                            }
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 9)).foregroundStyle(.orange)
                                Text(entry.writeFormatted)
                                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.orange)
                            }
                        }

                        // Bar
                        let maxIO = vm.diskIOProcesses.first.map { $0.readPerSec + $0.writePerSec } ?? 1
                        let fraction = CGFloat(entry.readPerSec + entry.writePerSec) / CGFloat(max(1, maxIO))
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.15))
                                RoundedRectangle(cornerRadius: 2).fill(Color.teal)
                                    .frame(width: geo.size.width * fraction)
                            }
                        }
                        .frame(width: 60, height: 6)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            }
        }
    }

    // MARK: - Computed

    private var totalDouble: Double { Double(max(1, vm.info.totalBytes)) }
    private var wiredFraction:      Double { Double(vm.wiredBytes)      / totalDouble }
    private var activeFraction:     Double { Double(vm.activeBytes)     / totalDouble }
    private var compressedFraction: Double { Double(vm.compressedBytes) / totalDouble }

    private var pressureColor: Color {
        switch vm.info.pressureLevel {
        case .normal: return .green; case .warning: return .orange; case .critical: return .red
        }
    }

    private var recommendation: (text: String, icon: String, color: Color)? {
        if vm.info.usagePercent > 90 {
            return ("Memory is critically low. Close unused apps or restart.", "exclamationmark.triangle.fill", .red)
        }
        if vm.swapUsed > 2_000_000_000 {
            return ("High swap usage — consider upgrading RAM.", "exclamationmark.triangle.fill", .orange)
        }
        if vm.info.usagePercent > 80 {
            return ("Memory usage is high. Close unused apps.", "info.circle.fill", .orange)
        }
        if vm.compressedBytes > vm.info.totalBytes / 4 {
            return ("Memory is being compressed. Close some apps.", "info.circle.fill", .blue)
        }
        return nil
    }

    // MARK: - Subviews

    private func legendItem(_ label: String, color: Color, bytes: Int64, subtitle: String) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(label).font(.system(size: 12, weight: .medium))
                    Spacer()
                    Text(fmt(bytes)).font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary).contentTransition(.numericText())
                }
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: bytes)
    }

    private func memRow(_ label: String, _ value: String, _ color: Color,
                        icon: String, subtitle: String? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 13))
                .foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
                if let sub = subtitle { Text(sub).font(.system(size: 10)).foregroundStyle(.tertiary) }
            }
            Spacer()
            Text(value).font(.system(size: 13, weight: .medium)).foregroundStyle(color)
                .monospacedDigit().contentTransition(.numericText())
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func processRow(_ proc: ProcessMemoryInfo, rank: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(rank)").font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.tertiary).frame(width: 16, alignment: .trailing)
            Image(systemName: appIcon(for: proc.name))
                .font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 20)
            Text(proc.name).font(.system(size: 13)).lineLimit(1)
            Spacer()
            let maxMem = vm.topProcesses.first?.memoryBytes ?? 1
            let fraction = CGFloat(proc.memoryBytes) / CGFloat(maxMem)
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 2)
                    .fill(barColor(for: rank).opacity(0.3))
                    .frame(width: geo.size.width * fraction, height: 8)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 60, height: 16)
            Text(proc.memoryFormatted)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary).frame(width: 72, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .animation(.easeInOut(duration: 0.3), value: proc.memoryBytes)
    }

    private func leakStat(_ title: String, _ value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10)).foregroundStyle(color)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
        }
        .padding(10).background(color.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func barColor(for rank: Int) -> Color {
        switch rank { case 1: return .red; case 2: return .orange; case 3: return .yellow; default: return .teal }
    }

    private func appIcon(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("chrome") || n.contains("safari") || n.contains("firefox") { return "globe" }
        if n.contains("xcode") { return "hammer" }
        if n.contains("slack") || n.contains("teams") || n.contains("zoom") { return "message" }
        if n.contains("finder") { return "folder" }
        if n.contains("music") || n.contains("spotify") { return "music.note" }
        if n.contains("code") { return "chevron.left.forwardslash.chevron.right" }
        if n.contains("terminal") || n.contains("iterm") { return "terminal" }
        if n.contains("mail") { return "envelope" }
        return "app.fill"
    }

    private func fmt(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}

// MARK: - LeakSparkline

struct LeakSparkline: View {
    let samples: [Int64]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let maxVal = samples.max() ?? 1
            let minVal = samples.min() ?? 0
            let range = Double(max(1, maxVal - minVal))
            guard samples.count > 1 else { return AnyView(EmptyView()) }
            let step = w / CGFloat(samples.count - 1)

            return AnyView(ZStack {
                Path { path in
                    for (i, v) in samples.enumerated() {
                        let x = CGFloat(i) * step
                        let y = h - CGFloat(Double(v - minVal) / range) * h
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            })
        }
    }
}
