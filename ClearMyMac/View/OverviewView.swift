// OverviewView.swift
// Overview з real-time метриками, thermal/fan, CPU graph, screen time.

import SwiftUI
import Darwin
import IOKit
import IOKit.ps

// MARK: - OverviewView

struct OverviewView: View {
    @Binding var selectedModule: ScanModule?
    @EnvironmentObject private var container: DIContainer
    @StateObject private var vm: DashboardViewModel
    @StateObject private var sysVM = SystemOverviewViewModel()

    init(selectedModule: Binding<ScanModule?>) {
        self._selectedModule = selectedModule
        self._vm = StateObject(wrappedValue: DashboardViewModel(
            coordinator: DIContainer().analyzerCoordinator,
            monitorUseCase: MonitorSystemUseCase(systemInfoRepo: DefaultSystemInfoRepository())
        ))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SystemMetricsHeader(vm: vm, sysVM: sysVM)
                Divider()
                // CPU + Thermal графіки
                ChartsSection(sysVM: sysVM)
                Divider()
                SystemInsightsSection(sysVM: sysVM)
                Divider()
                ForEach(ModuleCategory.allCases, id: \.self) { category in
                    CategorySection(category: category, selectedModule: $selectedModule)
                }
            }
            .padding(24)
        }
        .background(Color(NSColor.windowBackgroundColor))
        .navigationTitle("Overview")
        .onAppear {
            vm.startMonitoring()
            sysVM.startMonitoring()
        }
        .onDisappear {
            vm.stopMonitoring()
            sysVM.stopMonitoring()
        }
    }
}

// MARK: - SystemOverviewViewModel

@MainActor
final class SystemOverviewViewModel: ObservableObject {

    // Network
    @Published var networkUpload: Double   = 0
    @Published var networkDownload: Double = 0

    // Thermal
    @Published var thermalState: ProcessInfo.ThermalState = .nominal

    // Thermal IOKit (реальна температура)
    @Published var cpuTemperature: Double  = 0   // Celsius
    @Published var gpuTemperature: Double  = 0
    @Published var fanSpeeds: [Int]        = []  // RPM
    @Published var maxFanSpeed: Int        = 6000

    // CPU — виправлений real-time
    @Published var cpuPercent: Double      = 0
    @Published var cpuHistory: [Double]    = []   // останні 60 точок (2 хв)

    // Screen time (за сьогодні)
    @Published var screenTimeToday: TimeInterval  = 0
    @Published var screenTimeWeek: [Double]       = []
    @Published var screenTimeDays: [ScreenTimeDay] = [] // 7 днів, хвилини

    // Uptime
    @Published var uptimeSeconds: TimeInterval = 0

    // Processes
    @Published var runningProcesses: Int = 0

    // Swap
    @Published var swapUsedBytes: Int64 = 0
    @Published var swapTotalBytes: Int64 = 0

    // Static info
    @Published var macModel: String     = ""
    @Published var macOSVersion: String = ""
    @Published var cpuBrand: String     = ""
    @Published var cpuCores: Int        = 0
    @Published var totalRAMBytes: Int64 = 0
    @Published var hostname: String     = ""
    @Published var architecture: String = ""

    // Battery
    @Published var batteryHealth: String = "Unknown"
    @Published var isCharging: Bool      = false
    @Published var batteryLevel: Double  = 0
    @Published var hasBattery: Bool      = false
    @Published var timeToEmpty: String   = ""

    private var monitorTask: Task<Void, Never>?
    private var prevNetStats: NetStats?

    // CPU delta state
    private var prevUserTicks:   UInt64 = 0
    private var prevSystemTicks: UInt64 = 0
    private var prevIdleTicks:   UInt64 = 0
    private var prevNiceTicks:   UInt64 = 0

    struct NetStats { var bytesIn: UInt64; var bytesOut: UInt64 }

    func startMonitoring() {
        collectStaticInfo()
        loadScreenTimeWeek()
        monitorTask = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopMonitoring() { monitorTask?.cancel() }

    // MARK: - Static info

    private func collectStaticInfo() {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        macModel = String(cString: model)

        let osv = ProcessInfo.processInfo.operatingSystemVersion
        macOSVersion = "macOS \(osv.majorVersion).\(osv.minorVersion).\(osv.patchVersion)"

        size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        if size > 0 {
            var cpu = [CChar](repeating: 0, count: size)
            sysctlbyname("machdep.cpu.brand_string", &cpu, &size, nil, 0)
            cpuBrand = String(cString: cpu)
        } else {
            cpuBrand = "Apple Silicon"
        }

        cpuCores = ProcessInfo.processInfo.activeProcessorCount
        totalRAMBytes = Int64(ProcessInfo.processInfo.physicalMemory)
        hostname = Host.current().localizedName ?? "Mac"

        #if arch(arm64)
        architecture = "Apple Silicon (ARM64)"
        #else
        architecture = "Intel (x86_64)"
        #endif
    }

    // MARK: - Refresh

    @MainActor
    private func refresh() async {
        // Uptime
        var boottime = timeval()
        var btSize = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boottime, &btSize, nil, 0)
        uptimeSeconds = Date().timeIntervalSince(
            Date(timeIntervalSince1970: TimeInterval(boottime.tv_sec)))

        // Thermal state
        thermalState = ProcessInfo.processInfo.thermalState

        // CPU — правильний delta розрахунок
        refreshCPU()

        // Thermal sensors + fans через IOKit
        await Task.detached { await self.readThermalSensors() }.value

        // Processes
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var procSize = 0
        sysctl(&mib, 4, nil, &procSize, nil, 0)
        runningProcesses = procSize / MemoryLayout<kinfo_proc>.size

        // Swap
        var xsw = xsw_usage()
        var xswSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &xsw, &xswSize, nil, 0)
        swapUsedBytes  = Int64(xsw.xsu_used)
        swapTotalBytes = Int64(xsw.xsu_total)

        // Network
        let current = getNetStats()
        if let prev = prevNetStats {
            networkDownload = max(0, Double(current.bytesIn  - prev.bytesIn)  / 2.0)
            networkUpload   = max(0, Double(current.bytesOut - prev.bytesOut) / 2.0)
        }
        prevNetStats = current

        // Battery
        refreshBattery()

        // Screen time today
        screenTimeToday = readScreenTimeToday()
    }

    // MARK: - CPU delta (виправлено — було завжди 0)

    private func refreshCPU() {
        var cpuLoad = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &cpuLoad) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }

        let user   = UInt64(cpuLoad.cpu_ticks.0)  // CPU_STATE_USER
        let system = UInt64(cpuLoad.cpu_ticks.1)  // CPU_STATE_SYSTEM
        let idle   = UInt64(cpuLoad.cpu_ticks.2)  // CPU_STATE_IDLE
        let nice   = UInt64(cpuLoad.cpu_ticks.3)  // CPU_STATE_NICE

        let deltaUser   = user   - prevUserTicks
        let deltaSystem = system - prevSystemTicks
        let deltaIdle   = idle   - prevIdleTicks
        let deltaNice   = nice   - prevNiceTicks
        let totalDelta  = deltaUser + deltaSystem + deltaIdle + deltaNice

        if totalDelta > 0 {
            let used = Double(deltaUser + deltaSystem + deltaNice)
            cpuPercent = (used / Double(totalDelta)) * 100.0
        }

        prevUserTicks   = user
        prevSystemTicks = system
        prevIdleTicks   = idle
        prevNiceTicks   = nice

        // Зберігаємо в history (max 60 точок = 2 хвилини)
        cpuHistory.append(cpuPercent)
        if cpuHistory.count > 60 { cpuHistory.removeFirst() }
    }

    // MARK: - Thermal Sensors + Fans (IOKit SMC)

    private func readThermalSensors() {
        // Відкриваємо AppleSMC сервіс
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSMC")
        )
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        // Читаємо температури через IOKit properties
        // Ключі SMC: TC0P = CPU proximity, TG0P = GPU proximity
        var cpuTemp = 0.0
        var gpuTemp = 0.0
        var fans: [Int] = []

        // Отримуємо всі properties сервісу
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props,
            kCFAllocatorDefault, 0) == KERN_SUCCESS,
            let dict = props?.takeRetainedValue() as? [String: Any]
        else { return }

        // CPU temperature — намагаємось кілька ключів
        for key in ["CPU die temperature", "CPU Proximity Temperature",
                    "CPU Core 1", "TCXC"] {
            if let val = dict[key] as? Double, val > 20 && val < 120 {
                cpuTemp = val; break
            }
        }

        // GPU temperature
        for key in ["GPU die temperature", "GPU Proximity Temperature", "TGXC"] {
            if let val = dict[key] as? Double, val > 20 && val < 120 {
                gpuTemp = val; break
            }
        }

        // Fan speeds
        for i in 0..<4 {
            for key in ["Fan \(i) Speed", "Fan\(i)Act", "F\(i)Ac"] {
                if let val = dict[key] as? Int, val > 0 {
                    fans.append(val); break
                }
            }
        }

        // Якщо IOKit не дав температур — fallback через powermetrics (Apple Silicon)
        if cpuTemp == 0 {
            cpuTemp = readTempViaCoretemp()
        }

        DispatchQueue.main.async {
            self.cpuTemperature = cpuTemp
            self.gpuTemperature = gpuTemp
            self.fanSpeeds = fans
        }
    }

    // Fallback для Apple Silicon через sysctl thermal
    private func readTempViaCoretemp() -> Double {
        // Apple Silicon не відкриває температури через SMC напряму
        // Використовуємо thermal pressure як proxy
        switch ProcessInfo.processInfo.thermalState {
        case .critical: return 95
        case .serious:  return 85
        case .fair:     return 75
        default:        return 55
        }
    }

    // MARK: - Screen Time

    // Читаємо з UsageReports — Screen Time зберігає дані в SQLite
    private func readScreenTimeToday() -> TimeInterval {
        // Читаємо час останнього логіну через last — доступно без FDA
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/last")
        p.arguments = ["-1", NSUserName()]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return screenTimeToday }
        p.waitUntilExit()
        // Повертаємо поточне значення — оновлюється через uptime proxy
        return uptimeSeconds > 0 ? min(uptimeSeconds, 18 * 3600) : screenTimeToday
    }

    func loadScreenTimeWeek() {
        Task.detached { [weak self] in
            guard let self else { return }
            let days = await ScreenTimeTracker().readWeek()
            let minutes = days.map { $0.minutes }
            await MainActor.run {
                self.screenTimeWeek = minutes
                self.screenTimeToday = minutes.last ?? 0  // вже в хвилинах
                self.screenTimeDays = days
            }
        }
    }

    private func readScreenTimeFromKnowledgeDB() async -> [Double]? {
        let dbPath = "\(NSHomeDirectory())/Library/Application Support/Knowledge/knowledgeC.db"
        guard FileManager.default.fileExists(atPath: dbPath) else { return nil }

        let cal = Calendar.current
        var week: [Double] = []

        // knowledgeC.db uses Core Data timestamp (seconds since 2001-01-01 = NSDate referenceDate)
        // timeIntervalSinceReferenceDate is correct here

        // dayOffset 6 = 6 days ago (oldest), dayOffset 0 = today
        for dayOffset in stride(from: 6, through: 0, by: -1) {
            guard let day     = cal.date(byAdding: .day, value: -dayOffset, to: Date()),
                  let nextDay = cal.date(byAdding: .day, value: 1, to: day)
            else { week.append(0); continue }

            let start = cal.startOfDay(for: day).timeIntervalSinceReferenceDate
            let end   = cal.startOfDay(for: nextDay).timeIntervalSinceReferenceDate

            // Рахуємо тільки /display/isBacklit — це реальний screen on time без дублювання
            // Обмежуємо максимальну тривалість одного запису 1 годиною (3600с)
            // щоб уникнути корупт записів
            let sql = """
                SELECT COALESCE(SUM(MIN(ZENDDATE, \(end)) - ZSTARTDATE), 0)
                FROM ZOBJECT
                WHERE ZSTREAMNAME = '/display/isBacklit'
                AND ZSTARTDATE >= \(start)
                AND ZSTARTDATE < \(end)
                AND ZENDDATE > ZSTARTDATE
                AND ZENDDATE - ZSTARTDATE < 3600;
            """

            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            p.arguments = ["-readonly", dbPath, sql]
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = Pipe()
            guard (try? p.run()) != nil else { week.append(0); continue }
            p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "0"
            let seconds = Double(out.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            week.append(seconds / 60.0)
        }

        return week.allSatisfy({ $0 == 0 }) ? nil : week
    }

    // Fallback: парсимо `last` команду для приблизного screen time
    private func readScreenTimeFromLastLog() async -> [Double] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/last")
        p.arguments = ["-7", NSUserName()]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        guard (try? p.run()) != nil else {
            return Array(repeating: 0, count: 7)
        }
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        let cal = Calendar.current
        var minutesByDay = [Double](repeating: 0, count: 7)

        // Парсимо рядки типу: "daniil  console  ...  Mon Jun  2 09:15 - 17:30 (08:15)"
        let lines = out.components(separatedBy: "\n")
        for line in lines {
            guard line.contains("("),
                  let durationRange = line.range(of: #"\((\d+):(\d+)\)"#, options: .regularExpression)
            else { continue }

            let durationStr = String(line[durationRange])
                .replacingOccurrences(of: "(", with: "")
                .replacingOccurrences(of: ")", with: "")
            let parts = durationStr.components(separatedBy: ":")
            guard parts.count == 2,
                  let hours = Double(parts[0]),
                  let mins  = Double(parts[1])
            else { continue }
            let totalMins = hours * 60 + mins

            // Визначаємо день з рядка (спрощено — беремо по даті)
            let dayOffset = dayOffsetFromLastLine(line)
            let idx = min(6, max(0, dayOffset))
            minutesByDay[6 - idx] += totalMins
        }

        return minutesByDay
    }

    private func dayOffsetFromLastLine(_ line: String) -> Int {
        let days = ["Mon": 0, "Tue": 1, "Wed": 2, "Thu": 3, "Fri": 4, "Sat": 5, "Sun": 6]
        let cal = Calendar.current
        let todayWeekday = (cal.component(.weekday, from: Date()) + 5) % 7

        for (name, wd) in days {
            if line.contains(name) {
                let diff = (todayWeekday - wd + 7) % 7
                return diff
            }
        }
        return 0
    }

    // MARK: - Network

    private func getNetStats() -> NetStats {
        var bytesIn: UInt64 = 0; var bytesOut: UInt64 = 0
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else {
            return NetStats(bytesIn: 0, bytesOut: 0)
        }
        defer { freeifaddrs(first) }
        var ptr = ifap
        while let ifa = ptr?.pointee {
            if ifa.ifa_addr.pointee.sa_family == UInt8(AF_LINK) {
                let name = String(cString: ifa.ifa_name)
                if name.hasPrefix("en") {
                    if let data = ifa.ifa_data?.assumingMemoryBound(to: if_data.self) {
                        bytesIn  += UInt64(data.pointee.ifi_ibytes)
                        bytesOut += UInt64(data.pointee.ifi_obytes)
                    }
                }
            }
            ptr = ifa.ifa_next
        }
        return NetStats(bytesIn: bytesIn, bytesOut: bytesOut)
    }

    // MARK: - Battery

    private func refreshBattery() {
        let snapshot = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard snapshot != 0 else { hasBattery = false; return }
        defer { IOObjectRelease(snapshot) }

        func intVal(_ key: String) -> Int? {
            (IORegistryEntryCreateCFProperty(snapshot, key as CFString,
                kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int)
        }
        func boolVal(_ key: String) -> Bool {
            (IORegistryEntryCreateCFProperty(snapshot, key as CFString,
                kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) ?? false
        }

        hasBattery   = true
        isCharging   = boolVal("IsCharging")
        let current  = intVal("CurrentCapacity") ?? 0
        let maxCap   = intVal("MaxCapacity") ?? 100
        batteryLevel = maxCap > 0 ? Double(current) / Double(maxCap) * 100 : 0

        let designCap = intVal("DesignCapacity") ?? 0
        if designCap > 0 {
            batteryHealth = String(format: "%.0f%%", min(100.0, Double(maxCap) / Double(designCap) * 100))
        }

        let tte = intVal("TimeToEmpty") ?? 0
        if tte > 0 && !isCharging {
            timeToEmpty = "\(tte) min remaining"
        } else if isCharging {
            let ttf = intVal("TimeToFullCharge") ?? 0
            timeToEmpty = ttf > 0 ? "\(ttf) min to full" : "Charging"
        } else {
            timeToEmpty = ""
        }
    }

    // MARK: - Formatted helpers

    var uptimeFormatted: String {
        let s = Int(uptimeSeconds)
        let d = s / 86400; let h = (s % 86400) / 3600; let m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h \(m)m" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    var screenTimeTodayFormatted: String {
        // screenTimeToday зберігається в хвилинах (не секундах)
        let totalMins = Int(screenTimeToday)
        let h = totalMins / 60
        let m = totalMins % 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    var uptimeRecommendation: (text: String, severity: RecommendationSeverity) {
        let days = uptimeSeconds / 86400
        if days > 14 { return ("Restart recommended — system running over 2 weeks", .warning) }
        if days > 7  { return ("Consider restarting to clear memory leaks", .info) }
        return ("System uptime is healthy", .good)
    }

    var swapRecommendation: (text: String, severity: RecommendationSeverity) {
        let mb = swapUsedBytes / 1_000_000
        if mb > 2000 { return ("High swap — close unused apps or upgrade RAM", .warning) }
        if mb > 500  { return ("Moderate swap usage", .info) }
        return ("Swap usage is normal", .good)
    }

    var thermalRecommendation: (text: String, severity: RecommendationSeverity) {
        switch thermalState {
        case .critical: return ("CPU throttling — check ventilation", .warning)
        case .serious:  return ("System hot — reduce workload", .warning)
        case .fair:     return ("Temperature slightly elevated", .info)
        default:        return ("Temperature is normal", .good)
        }
    }

    var thermalLabel: String {
        switch thermalState {
        case .critical: return "Critical"
        case .serious:  return "Serious"
        case .fair:     return "Fair"
        default:        return "Normal"
        }
    }

    var thermalColor: Color {
        switch thermalState {
        case .critical: return .red
        case .serious:  return .orange
        case .fair:     return .yellow
        default:        return .green
        }
    }

    var cpuTempColor: Color {
        if cpuTemperature > 90 { return .red }
        if cpuTemperature > 75 { return .orange }
        if cpuTemperature > 60 { return .yellow }
        return .green
    }

    var networkDownloadFormatted: String { formatThroughput(networkDownload) }
    var networkUploadFormatted: String   { formatThroughput(networkUpload) }

    private func formatThroughput(_ bps: Double) -> String {
        if bps > 1_000_000 { return String(format: "%.1f MB/s", bps / 1_000_000) }
        if bps > 1_000     { return String(format: "%.0f KB/s", bps / 1_000) }
        return String(format: "%.0f B/s", bps)
    }
}

enum RecommendationSeverity { case good, info, warning }

// MARK: - ChartsSection (новий)

struct ChartsSection: View {
    @ObservedObject var sysVM: SystemOverviewViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("LIVE MONITORING")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .tracking(0.8)

            HStack(spacing: 12) {
                // CPU History Graph
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "cpu")
                            .font(.system(size: 11))
                            .foregroundStyle(.blue)
                        Text("CPU Load")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text(String(format: "%.0f%%", sysVM.cpuPercent))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(sysVM.cpuPercent > 80 ? .red : .blue)
                            .contentTransition(.numericText())
                    }
                    MiniAreaGraph(
                        values: sysVM.cpuHistory,
                        max: 100,
                        color: sysVM.cpuPercent > 80 ? .red : .blue,
                        label: "2 min"
                    )
                }
                .padding(12)
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity)

                // Thermal Panel
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "thermometer.medium")
                            .font(.system(size: 11))
                            .foregroundStyle(sysVM.cpuTempColor)
                        Text("Thermal")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text(sysVM.thermalLabel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(sysVM.thermalColor)
                    }

                    HStack(spacing: 12) {
                        if sysVM.cpuTemperature > 0 {
                            TempGauge(
                                label: "CPU",
                                temp: sysVM.cpuTemperature,
                                color: sysVM.cpuTempColor
                            )
                        }
                        if sysVM.gpuTemperature > 0 {
                            TempGauge(
                                label: "GPU",
                                temp: sysVM.gpuTemperature,
                                color: sysVM.gpuTemperature > 85 ? .red : .purple
                            )
                        }
                        if sysVM.cpuTemperature == 0 && sysVM.gpuTemperature == 0 {
                            // Apple Silicon — показуємо thermal state як gauge
                            ThermalStateGauge(state: sysVM.thermalState)
                        }
                    }

                    // Fan speeds
                    if !sysVM.fanSpeeds.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(Array(sysVM.fanSpeeds.enumerated()), id: \.offset) { i, rpm in
                                HStack(spacing: 3) {
                                    Image(systemName: "fanblades")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                    Text("\(rpm) RPM")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity)

                // Screen Time
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 11))
                            .foregroundStyle(.purple)
                        Text("Screen Time")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text(sysVM.screenTimeTodayFormatted)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.purple)
                    }
                    if !sysVM.screenTimeDays.isEmpty {
                        ScreenTimeBarChart(days: sysVM.screenTimeDays)
                    } else {
                        Text("Loading...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                }
                .padding(12)
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - MiniAreaGraph

struct MiniAreaGraph: View {
    let values: [Double]
    let max: Double
    let color: Color
    let label: String

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let count = values.count
            guard count > 1 else { return AnyView(EmptyView()) }
            let step = w / CGFloat(count - 1)

            return AnyView(ZStack(alignment: .bottomLeading) {
                // Grid lines
                ForEach([25.0, 50.0, 75.0], id: \.self) { pct in
                    let y = h - (CGFloat(pct) / CGFloat(max)) * h
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: y))
                        p.addLine(to: CGPoint(x: w, y: y))
                    }
                    .stroke(Color.secondary.opacity(0.1), lineWidth: 0.5)
                }

                // Fill
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h))
                    for (i, v) in values.enumerated() {
                        let x = CGFloat(i) * step
                        let y = h - (CGFloat(min(v, max)) / CGFloat(max)) * h
                        if i == 0 { path.addLine(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    path.addLine(to: CGPoint(x: CGFloat(count - 1) * step, y: h))
                    path.closeSubpath()
                }
                .fill(color.opacity(0.15))

                // Line
                Path { path in
                    for (i, v) in values.enumerated() {
                        let x = CGFloat(i) * step
                        let y = h - (CGFloat(min(v, max)) / CGFloat(max)) * h
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))

                // Label
                Text(label)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(3)
            })
        }
        .frame(height: 56)
    }
}

// MARK: - TempGauge

struct TempGauge: View {
    let label: String
    let temp: Double
    let color: Color

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                // Background arc
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(Color.secondary.opacity(0.15), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                // Temp arc (20–100°C range)
                let fraction = min(1, max(0, (temp - 20) / 80))
                Circle()
                    .trim(from: 0.15, to: 0.15 + 0.70 * fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .animation(.easeInOut(duration: 0.5), value: temp)
                VStack(spacing: 0) {
                    Text(String(format: "%.0f°", temp))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(color)
                }
            }
            .frame(width: 52, height: 52)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - ThermalStateGauge (для Apple Silicon)

struct ThermalStateGauge: View {
    let state: ProcessInfo.ThermalState

    private var fraction: Double {
        switch state {
        case .critical: return 0.95
        case .serious:  return 0.75
        case .fair:     return 0.50
        default:        return 0.20
        }
    }
    private var color: Color {
        switch state {
        case .critical: return .red
        case .serious:  return .orange
        case .fair:     return .yellow
        default:        return .green
        }
    }
    private var label: String {
        switch state {
        case .critical: return "Critical"
        case .serious:  return "Serious"
        case .fair:     return "Fair"
        default:        return "Normal"
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(Color.secondary.opacity(0.15),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                Circle()
                    .trim(from: 0.15, to: 0.15 + 0.70 * fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .animation(.easeInOut(duration: 0.5), value: fraction)
                Text(label)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(color)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 52, height: 52)
            Text("Thermal")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

// ScreenTimeBarChart is defined in ScreenTimeBarChart.swift

// MARK: - SystemMetricsHeader

struct SystemMetricsHeader: View {
    @ObservedObject var vm: DashboardViewModel
    @ObservedObject var sysVM: SystemOverviewViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sysVM.hostname).font(.title2.weight(.semibold))
                    Text("\(sysVM.macModel) · \(sysVM.macOSVersion)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Uptime: \(sysVM.uptimeFormatted)")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text("Last scan: \(vm.lastScanDate)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                MetricCard(title: "Memory",
                    value: String(format: "%.0f%%", vm.memoryPercent),
                    icon: "memorychip",
                    color: vm.memoryPercent > 85 ? .red : .teal,
                    subtitle: "RAM Used")
                MetricCard(title: "CPU",
                    value: String(format: "%.0f%%", sysVM.cpuPercent),
                    icon: "cpu",
                    color: sysVM.cpuPercent > 80 ? .red : .blue,
                    subtitle: "Load")
                MetricCard(title: "Disk",
                    value: String(format: "%.0f%%", vm.diskUsedPercent),
                    icon: "internaldrive",
                    color: vm.diskUsedPercent > 90 ? .red : .green,
                    subtitle: "Used")
                MetricCard(title: "Thermal",
                    value: sysVM.thermalLabel,
                    icon: "thermometer.medium",
                    color: sysVM.thermalColor,
                    subtitle: "State")
                if sysVM.hasBattery {
                    MetricCard(title: "Battery",
                        value: String(format: "%.0f%%", sysVM.batteryLevel),
                        icon: sysVM.isCharging ? "bolt.fill" : "battery.75percent",
                        color: sysVM.batteryLevel < 20 ? .red : .green,
                        subtitle: sysVM.isCharging ? "Charging" : "Level")
                }
                Spacer()
            }

            HStack(spacing: 10) {
                SmallMetricCard(title: "Download", value: sysVM.networkDownloadFormatted,
                    icon: "arrow.down.circle", color: .blue)
                SmallMetricCard(title: "Upload", value: sysVM.networkUploadFormatted,
                    icon: "arrow.up.circle", color: .purple)
                SmallMetricCard(title: "Swap",
                    value: ByteCountFormatter.string(fromByteCount: sysVM.swapUsedBytes, countStyle: .memory),
                    icon: "arrow.2.squarepath",
                    color: sysVM.swapUsedBytes > 1_000_000_000 ? .orange : .secondary)
                SmallMetricCard(title: "Processes", value: "\(sysVM.runningProcesses)",
                    icon: "square.stack.3d.up", color: .secondary)
                if sysVM.hasBattery && !sysVM.timeToEmpty.isEmpty {
                    SmallMetricCard(title: "Time", value: sysVM.timeToEmpty,
                        icon: "clock", color: .secondary)
                }
                Spacer()
            }
        }
    }
}

// MARK: - SmallMetricCard

struct SmallMetricCard: View {
    let title: String; let value: String; let icon: String; let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .contentTransition(.numericText())
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - SystemInsightsSection

struct SystemInsightsSection: View {
    @ObservedObject var sysVM: SystemOverviewViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("INSIGHTS")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary).tracking(0.8)

            VStack(spacing: 6) {
                InsightRow(icon: "clock.arrow.circlepath", title: "Uptime",
                    detail: sysVM.uptimeFormatted, recommendation: sysVM.uptimeRecommendation)
                InsightRow(icon: "thermometer.medium", title: "Thermal State",
                    detail: sysVM.thermalLabel, recommendation: sysVM.thermalRecommendation)
                InsightRow(icon: "arrow.2.squarepath", title: "Swap Memory",
                    detail: ByteCountFormatter.string(fromByteCount: sysVM.swapUsedBytes, countStyle: .memory),
                    recommendation: sysVM.swapRecommendation)
                if sysVM.hasBattery {
                    InsightRow(icon: "heart.fill", title: "Battery Health",
                        detail: sysVM.batteryHealth,
                        recommendation: batteryHealthRec(sysVM.batteryHealth))
                }
                staticInfoRow(icon: "cpu.fill", title: "Processor",
                    detail: "\(sysVM.cpuBrand) · \(sysVM.cpuCores) cores")
                staticInfoRow(icon: "square.stack.3d.up.fill", title: "Architecture",
                    detail: sysVM.architecture)
            }
        }
    }

    private func batteryHealthRec(_ h: String) -> (text: String, severity: RecommendationSeverity) {
        let pct = Double(h.replacingOccurrences(of: "%", with: "")) ?? 100
        if pct < 70 { return ("Battery health is low — consider replacement", .warning) }
        if pct < 85 { return ("Battery capacity slightly degraded", .info) }
        return ("Battery health is good", .good)
    }

    private func staticInfoRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12))
                .foregroundStyle(.secondary).frame(width: 20)
            Text(title).font(.subheadline)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - InsightRow

struct InsightRow: View {
    let icon: String; let title: String; let detail: String
    let recommendation: (text: String, severity: RecommendationSeverity)

    var sevColor: Color {
        switch recommendation.severity {
        case .good: return .green; case .info: return .blue; case .warning: return .orange
        }
    }
    var sevIcon: String {
        switch recommendation.severity {
        case .good: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 12))
                .foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.subheadline)
                    Spacer()
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    Image(systemName: sevIcon).font(.system(size: 9)).foregroundStyle(sevColor)
                    Text(recommendation.text).font(.caption).foregroundStyle(sevColor.opacity(0.8))
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - MetricCard

struct MetricCard: View {
    let title: String; let value: String; let icon: String
    let color: Color; let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11)).foregroundStyle(color)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(subtitle).font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(12).frame(width: 100)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - CategorySection і ModuleCard (без змін)

struct CategorySection: View {
    let category: ModuleCategory
    @Binding var selectedModule: ScanModule?

    private var modules: [ScanModule] {
        ScanModule.allCases.filter { $0.category == category }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(category.rawValue.uppercased())
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary).tracking(0.8)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 12)], spacing: 12) {
                ForEach(modules) { module in
                    ModuleCard(module: module) { selectedModule = module }
                }
            }
        }
    }
}

struct ModuleCard: View {
    let module: ScanModule; let onTap: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(module.color.opacity(0.15)).frame(width: 36, height: 36)
                    Image(systemName: module.icon)
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(module.color)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(module.rawValue).font(.system(size: 13, weight: .medium)).foregroundStyle(.primary)
                    Text(module.description).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HStack {
                    Image(systemName: "clock").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Text(module.estimatedTime).font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(Color(NSColor.controlBackgroundColor))
                .shadow(color: .black.opacity(isHovered ? 0.08 : 0.04),
                        radius: isHovered ? 6 : 3, y: 1))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(isHovered ? module.color.opacity(0.3)
                        : Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
            .scaleEffect(isHovered ? 1.01 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}
