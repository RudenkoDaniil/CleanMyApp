// ResultsView.swift
import SwiftUI

struct ResultsView: View {
    @ObservedObject var vm: ModuleScanViewModel
    @EnvironmentObject var container: DIContainer
 
    var body: some View {
        if let data = vm.result {
            resultContent(for: data)
        } else {
            EmptyResultView(module: vm.module, phase: vm.phase)
        }
    }
 
    @ViewBuilder
    private func resultContent(for data: ScanResultData) -> some View {
        switch data {
        // Clean
        case .junkFiles(let items, let total, let trashItems, let trashSize):
            JunkResultsView(items: items, totalSize: total,
                            trashItems: trashItems, trashSize: trashSize, vm: vm)
        case .largeFiles(let output):
            LargeFilesResultView(output: output)
        case .duplicates(let groups, let wasted):
            DuplicatesResultView(groups: groups, wastedBytes: wasted)
        // Apps
        case .apps(let list, let total):
            AppsResultView(apps: list, totalSize: total)
        case .startupItems(let items, let enabled):
            StartupResultView(items: items, enabledCount: enabled)
        // System
        case .memory(let info):
            MemoryResultView(info: info)
        case .disk(let info):
            DiskResultView(info: info)
        case .battery(let macBook, let connected):
            BatteryResultView(macBook: macBook, connected: connected)
        // Storage
        case .emailAttachments(let attachments, let total, let dupSize):
            EmailAttachmentsResultView(attachments: attachments, totalSize: total, duplicatesSize: dupSize)
        case .browserCache(let items, let total, let byBrowser):
            BrowserCacheResultView(items: items, totalSize: total, byBrowser: byBrowser)
        case .iosBackups(let backups, let total, let oldSize):
            IOSBackupsResultView(backups: backups, totalSize: total, oldSize: oldSize)
        case .xcodeBloat(let items, let total, let safeSize):
            XcodeBloatResultView(items: items, totalSize: total, safeSize: safeSize)
        case .timeMachine(let output):
            TimeMachineResultView(output: output)
        // Security
        case .privacy(let summaries, let fda):
            PrivacyResultView(summaries: summaries, hasFullDiskAccess: fda)
        case .security(let result):
            SecurityResultView(result: result)
        // Network
        case .network(let scan):
            NetworkResultView(scan: scan)
        // AI
        case .assistant:
            AssistantResultView(vm: container.makeAssistantViewModel())
        // Diagnostics
        case .bootTime(let output):
            BootTimeResultView(output: output)
        case .energy(let output):
            EnergyResultView(output: output)
        case .suspiciousProcesses(let output):
            SuspiciousProcessResultView(output: output)
        case .loginItemsAudit(let audits):
            LoginItemsAuditResultView(audits: audits)
        case .openPorts(let output):
            OpenPortsResultView(output: output)
        case .diskIO(let output):
            DiskIOResultView(output: output)
        }
    }
}
         

// MARK: - EmptyResultView
struct EmptyResultView: View {
    let module: ScanModule
    let phase: ScanPhase

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: phase == .scanning ? "arrow.triangle.2.circlepath" : module.icon)
                .font(.system(size: 44))
                .foregroundStyle(module.color.opacity(0.35))
                .symbolEffect(.rotate, isActive: phase == .scanning)
            Text(phase == .scanning ? "Scanning…" : "Press Run Scan to start")
                .font(.title3).foregroundStyle(.secondary)
            Text(phase == .scanning ? "Results will appear here" : module.description)
                .font(.subheadline).foregroundStyle(.tertiary)
                .multilineTextAlignment(.center).padding(.horizontal, 40)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}


// MARK: ── LARGE FILES ─────────────────────────────────────────
struct FileListResultView: View {
    let items: [FileItem]
    let totalSize: Int64
    let title: String
    let emptyMessage: String

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text("\(items.count) files · \(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            Divider()

            if items.isEmpty {
                Spacer()
                Text(emptyMessage).foregroundStyle(.secondary)
                Spacer()
            } else {
                List(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: "doc.fill").foregroundStyle(.blue).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Text(item.url.deletingLastPathComponent().path)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary).lineLimit(1)
                        }
                        Spacer()
                        Text(item.sizeFormatted)
                            .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

// MARK: ── DUPLICATES ─────────────────────────────────────────
struct DuplicatesResultView: View {
    let groups: [[FileItem]]
    let wastedBytes: Int64

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(groups.count) duplicate groups").font(.headline)
                    Text("\(ByteCountFormatter.string(fromByteCount: wastedBytes, countStyle: .file)) wasted")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            Divider()

            if groups.isEmpty {
                Spacer(); Text("No duplicates found").foregroundStyle(.secondary); Spacer()
            } else {
                List {
                    ForEach(Array(groups.enumerated()), id: \.offset) { idx, group in
                        Section("Group \(idx + 1) · \(group.count) files · \(group.first?.sizeFormatted ?? "")") {
                            ForEach(group) { item in
                                HStack {
                                    Image(systemName: "doc.on.doc").foregroundStyle(.orange).frame(width: 18)
                                    Text(item.url.path)
                                        .font(.system(size: 11, design: .monospaced))
                                        .lineLimit(1).foregroundStyle(.secondary)
                                    Spacer()
                                    Text(item.sizeFormatted).font(.caption).monospacedDigit()
                                }
                                .contextMenu {
                                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}

// MARK: ── APPS ───────────────────────────────────────────────
struct AppsResultView: View {
    let apps: [AppInfo]
    let totalSize: Int64

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(apps.count) installed apps").font(.headline)
                    Text("Total: \(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            Divider()
            List(apps) { app in
                HStack(spacing: 10) {
                    // App icon
                    if let icon = NSWorkspace.shared.icon(forFile: app.url.path).bestRepresentation(for: NSRect(x:0,y:0,width:24,height:24), context: nil, hints: nil) {
                        if let cgImage = icon.cgImage(
                            forProposedRect: nil,
                            context: nil,
                            hints: nil
                        ) {
                            Image(
                                nsImage: NSImage(
                                    cgImage: cgImage,
                                    size: NSSize(width: 24, height: 24)
                                )
                            )
                        }
                    } else {
                        Image(systemName: "app.fill").foregroundStyle(.blue).frame(width: 24)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(app.name).font(.system(size: 12, weight: .medium))
                            if app.isSystemApp {
                                Text("System").font(.caption2).foregroundStyle(.secondary)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(.secondary.opacity(0.15)).clipShape(Capsule())
                            }
                        }
                        Text(app.version).font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: app.sizeBytes, countStyle: .file))
                        .font(.system(size: 11, weight: .medium)).monospacedDigit()
                }
                .padding(.vertical, 2)
                .contextMenu {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
                }
            }
            .listStyle(.plain)
        }
    }
}

// MARK: ── STARTUP ITEMS ──────────────────────────────────────
struct StartupResultView: View {
    let items: [StartupItem]
    let enabledCount: Int

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(items.count) startup items").font(.headline)
                    Text("\(enabledCount) enabled")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            Divider()

            if items.isEmpty {
                Spacer(); Text("No startup items found\n(Full Disk Access may be needed)")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center); Spacer()
            } else {
                List(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.kind == .launchDaemon ? "bolt.shield" : "play.circle")
                            .foregroundStyle(item.isEnabled ? .green : .secondary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.displayName).font(.system(size: 12, weight: .medium))
                            Text(item.kind.rawValue).font(.caption).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(item.isEnabled ? "Enabled" : "Disabled")
                            .font(.caption).foregroundStyle(item.isEnabled ? .green : .secondary)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.plain)
            }
        }
    }
}

/*
// MARK: ── MEMORY ─────────────────────────────────────────────
struct MemoryResultView: View {
    let info: MemoryInfo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Memory Usage").font(.headline).padding(.horizontal, 16).padding(.top, 16)

                // Usage ring
                HStack {
                    Spacer()
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 16)
                        Circle()
                            .trim(from: 0, to: info.usagePercent / 100)
                            .stroke(info.usagePercent > 85 ? Color.red : Color.teal,
                                    style: StrokeStyle(lineWidth: 16, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 2) {
                            Text(String(format: "%.0f%%", info.usagePercent))
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                            Text("Used").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 140, height: 140)
                    Spacer()
                }

                // Rows
                VStack(spacing: 0) {
                    memRow("Total",    ByteCountFormatter.string(fromByteCount: info.totalBytes,  countStyle: .memory), .primary)
                    Divider().padding(.leading, 16)
                    memRow("Used",     ByteCountFormatter.string(fromByteCount: info.usedBytes,   countStyle: .memory), .orange)
                    Divider().padding(.leading, 16)
                    memRow("Free",     ByteCountFormatter.string(fromByteCount: info.freeBytes,   countStyle: .memory), .green)
                    Divider().padding(.leading, 16)
                    memRow("Cached",   ByteCountFormatter.string(fromByteCount: info.cachedBytes, countStyle: .memory), .blue)
                    Divider().padding(.leading, 16)
                    memRow("Pressure", info.pressureLevel.rawValue.capitalized,
                           info.pressureLevel == .normal ? .green : info.pressureLevel == .warning ? .orange : .red)
                }
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                .padding(.horizontal, 16)
            }
        }
    }

    private func memRow(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 13, weight: .medium)).foregroundStyle(color).monospacedDigit()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}
*/
// MARK: ── DISK ───────────────────────────────────────────────
struct DiskResultView: View {
    let info: DiskInfo

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Disk Health").font(.headline).padding(.horizontal, 16).padding(.top, 16)

                // Bar
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Macintosh HD").font(.subheadline.weight(.medium))
                        Spacer()
                        Text(String(format: "%.1f%% used", info.usagePercent))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15)).frame(height: 24)
                            RoundedRectangle(cornerRadius: 6)
                                .fill(info.usagePercent > 90 ? Color.red : info.usagePercent > 75 ? Color.orange : Color.teal)
                                .frame(width: geo.size.width * info.usagePercent / 100, height: 24)
                        }
                    }
                    .frame(height: 24)
                    HStack {
                        Text(ByteCountFormatter.string(fromByteCount: info.usedBytes, countStyle: .file) + " used")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: info.freeBytes, countStyle: .file) + " free")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)

                // Details
                VStack(spacing: 0) {
                    diskRow("Total", ByteCountFormatter.string(fromByteCount: info.totalBytes, countStyle: .file))
                    Divider().padding(.leading, 16)
                    diskRow("File System", info.fileSystemType.uppercased())
                    Divider().padding(.leading, 16)
                    diskRow("S.M.A.R.T.", info.smart?.isHealthy == true ? "Healthy ✓" : info.smart == nil ? "N/A (APFS)" : "⚠ Warning")
                    if let temp = info.smart?.temperature, temp > 0 {
                        Divider().padding(.leading, 16)
                        diskRow("Temperature", "\(temp)°C")
                    }
                }
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                .padding(.horizontal, 16)
            }
        }
    }

    private func diskRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

// MARK: ── BATTERY ────────────────────────────────────────────
struct BatteryResultView: View {
    let macBook: DeviceBatteryInfo?
    let connected: [DeviceBatteryInfo]
 
    var allDevices: [DeviceBatteryInfo] {
        var list: [DeviceBatteryInfo] = []
        if let m = macBook { list.append(m) }
        list.append(contentsOf: connected)
        return list
    }
 
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Battery & Devices")
                        .font(.headline)
                    Spacer()
                    Text("\(allDevices.count) device\(allDevices.count == 1 ? "" : "s")")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16).padding(.top, 16)
 
                if allDevices.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "battery.slash")
                                .font(.system(size: 40)).foregroundStyle(.secondary)
                            Text("No battery devices found")
                                .foregroundStyle(.secondary)
                            Text("Desktop Mac or no Bluetooth devices connected")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.top, 40)
                        Spacer()
                    }
                } else {
                    ForEach(allDevices) { device in
                        DeviceBatteryCard(device: device)
                            .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 20)
        }
    }
}
 
// MARK: - DeviceBatteryCard
struct DeviceBatteryCard: View {
    let device: DeviceBatteryInfo
 
    private var healthColor: Color {
        guard let h = device.healthPercent else {
            return batteryColor(device.currentPercent)
        }
        return h >= 80 ? .green : h >= 60 ? .orange : .red
    }
 
    private func batteryColor(_ pct: Int) -> Color {
        pct > 40 ? .green : pct > 20 ? .orange : .red
    }
 
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
 
            // Header row
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(healthColor.opacity(0.15))
                        .frame(width: 36, height: 36)
                    Image(systemName: device.type.icon)
                        .font(.system(size: 18))
                        .foregroundStyle(healthColor)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.system(size: 13, weight: .semibold))
                    Text(device.type.rawValue)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
 
                // Charging badge
                if device.isCharging {
                    Label("Charging", systemImage: "bolt.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.orange.opacity(0.12))
                        .clipShape(Capsule())
                }
            }
 
            // Battery bar
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Charge")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(device.currentPercent)%")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(batteryColor(device.currentPercent))
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.secondary.opacity(0.15))
                            .frame(height: 8)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(batteryColor(device.currentPercent))
                            .frame(width: geo.size.width * Double(device.currentPercent) / 100.0, height: 8)
                    }
                }
                .frame(height: 8)
            }
 
            // AirPods — окремі рівні для L / R / Case
            if device.type == .airPods,
               device.airPodsLeft != nil || device.airPodsRight != nil || device.airPodsCase != nil {
                Divider()
                HStack(spacing: 12) {
                    if let left = device.airPodsLeft {
                        AirPodUnit(label: "L", percent: left)
                    }
                    if let right = device.airPodsRight {
                        AirPodUnit(label: "R", percent: right)
                    }
                    if let cas = device.airPodsCase {
                        AirPodUnit(label: "Case", percent: cas)
                    }
                }
            }
 
            // MacBook-only detailed rows
            if device.type == .macBook, let health = device.healthPercent {
                Divider()
 
                // Health bar
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Battery Health")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.0f%%", health))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(healthColor)
                        Text("· \(device.healthCondition.rawValue)")
                            .font(.system(size: 11))
                            .foregroundStyle(healthColor)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color.secondary.opacity(0.15)).frame(height: 8)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(healthColor)
                                .frame(width: geo.size.width * health / 100.0, height: 8)
                        }
                    }
                    .frame(height: 8)
                }
 
                // Warning if degraded
                if device.healthCondition != .normal {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(device.healthCondition == .serviceRecommended
                             ? "Battery service recommended. Consider visiting an Apple Store."
                             : "Battery should be replaced soon. Contact Apple Support.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
 
                // Detail grid
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    if let cycles = device.cycleCount {
                        detailCell("Cycle Count", "\(cycles)")
                    }
                    if let temp = device.temperature {
                        detailCell("Temperature", String(format: "%.0f°C", temp))
                    }
                    if let voltage = device.voltage {
                        detailCell("Voltage", String(format: "%.2f V", voltage))
                    }
                    if let amp = device.amperage {
                        detailCell("Amperage", "\(amp) mA")
                    }
                    if let tte = device.timeToEmpty {
                        detailCell("Time to Empty", "\(tte) min")
                    }
                    if let ttf = device.timeToFull {
                        detailCell("Time to Full", "\(ttf) min")
                    }
                    if let design = device.designCapacityMAh, let max = device.maxCapacityMAh {
                        detailCell("Capacity", "\(max) / \(design) mAh")
                    }
                    detailCell("Plugged In", device.isPluggedIn ? "Yes" : "No")
                }
            }
        }
        .padding(14)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5)
        )
    }
 
    private func detailCell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10)).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 12, weight: .medium)).monospacedDigit()
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
 
// MARK: - AirPodUnit
struct AirPodUnit: View {
    let label: String
    let percent: Int
 
    private var color: Color { percent > 40 ? .green : percent > 20 ? .orange : .red }
 
    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(color.opacity(0.2), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: Double(percent) / 100.0)
                    .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(percent)%")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(color)
            }
            .frame(width: 44, height: 44)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
/*
// MARK: ── PRIVACY ────────────────────────────────────────────
struct PrivacyResultView: View {
    let summaries: [PrivacySummaryItem]
    let hasFullDiskAccess: Bool
 
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Privacy Permissions").font(.headline)
                    Text("Full Disk Access: \(hasFullDiskAccess ? "Granted ✓" : "Denied ✗")")
                        .font(.subheadline)
                        .foregroundStyle(hasFullDiskAccess ? .green : .red)
                }
                Spacer()
            }
            .padding(16)
            Divider()
            List(summaries) { item in
                HStack(spacing: 10) {
                    Image(systemName: statusIcon(item.status))
                        .foregroundStyle(statusColor(item.status)).frame(width: 20)
                    Text(item.permission.displayName).font(.system(size: 13))
                    Spacer()
                    Text(item.status.rawValue.capitalized)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(statusColor(item.status))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(statusColor(item.status).opacity(0.12))
                        .clipShape(Capsule())
                }
                .padding(.vertical, 3)
            }
            .listStyle(.plain)
        }
    }
    private func statusIcon(_ s: PermissionStatus) -> String {
        switch s {
        case .authorized:    return "checkmark.circle.fill"
        case .denied:        return "xmark.circle.fill"
        case .notDetermined: return "questionmark.circle"
        case .restricted:    return "minus.circle.fill"
        }
    }
    private func statusColor(_ s: PermissionStatus) -> Color {
        switch s {
        case .authorized: return .green
        case .denied:     return .red
        default:          return .secondary
        }
    }
}
*/
/*
// MARK: ── SECURITY ───────────────────────────────────────────
struct SecurityResultView: View {
    let result: SecurityCheckResult

    var checks: [(String, Bool, String)] {[
        ("FileVault", result.fileVaultEnabled, "Disk encryption"),
        ("Gatekeeper", result.gatekeeperEnabled, "App verification"),
        ("SIP", result.sipEnabled, "System Integrity Protection"),
        ("Firewall", result.firewallEnabled, "Network protection"),
        ("Auto Update", result.autoUpdateEnabled, "Automatic updates"),
    ]}

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Score
                HStack {
                    Spacer()
                    VStack(spacing: 4) {
                        Text("\(result.securityScore)")
                            .font(.system(size: 52, weight: .bold, design: .rounded))
                            .foregroundStyle(result.securityScore >= 80 ? Color.green : result.securityScore >= 60 ? Color.orange : Color.red)
                        Text("out of 100").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.top, 16)

                VStack(spacing: 0) {
                    ForEach(Array(checks.enumerated()), id: \.offset) { idx, check in
                        if idx > 0 { Divider().padding(.leading, 16) }
                        HStack(spacing: 12) {
                            Image(systemName: check.1 ? "checkmark.shield.fill" : "xmark.shield.fill")
                                .foregroundStyle(check.1 ? .green : .red).frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(check.0).font(.system(size: 13, weight: .medium))
                                Text(check.2).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(check.1 ? "ON" : "OFF")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(check.1 ? .green : .red)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background((check.1 ? Color.green : Color.red).opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                .padding(.horizontal, 16)

                if !result.issues.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recommendations").font(.subheadline.weight(.medium)).padding(.horizontal, 16)
                        ForEach(result.issues, id: \.self) { issue in
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text(issue).font(.system(size: 12))
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
            .padding(.bottom, 20)
        }
    }
}
*/
/*
// MARK: ── NETWORK ────────────────────────────────────────────
struct NetworkResultView: View {
    let scan: NetworkScanResult

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {

                // ── Header
                HStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(scan.isConnected ? Color.green.opacity(0.15) : Color.red.opacity(0.15))
                            .frame(width: 52, height: 52)
                        Image(systemName: scan.isConnected ? "network" : "network.slash")
                            .font(.system(size: 24))
                            .foregroundStyle(scan.isConnected ? .green : .red)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(scan.isConnected ? "Connected" : "No Connection")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(scan.isConnected ? .green : .red)
                        Text("Primary: \(scan.primaryInterface) (\(scan.primaryType.rawValue))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 16)

                // ── Speed
                if scan.isConnected {
                    HStack(spacing: 12) {
                        SpeedCard(
                            label: "Download",
                            value: scan.speed.downloadFormatted,
                            icon: "arrow.down.circle.fill",
                            color: .blue
                        )
                        SpeedCard(
                            label: "Upload",
                            value: scan.speed.uploadFormatted,
                            icon: "arrow.up.circle.fill",
                            color: .orange
                        )
                        SpeedCard(
                            label: "TCP Active",
                            value: "\(scan.activeConnectionCount)",
                            icon: "point.3.connected.trianglepath.dotted",
                            color: .purple
                        )
                    }
                    .padding(.horizontal, 16)
                }

                // ── Wi-Fi
                if let wifi = scan.wifi {
                    SectionCard(title: "Wi-Fi") {
                        InfoRow(label: "Network", value: wifi.ssid)
                        InfoRow(label: "Signal",
                                value: "\(wifi.rssi) dBm — \(wifi.signalQuality)",
                                valueColor: signalColor(wifi.rssi))
                        InfoRow(label: "Signal bars", value: String(repeating: "●", count: wifi.signalBars) + String(repeating: "○", count: 4 - wifi.signalBars))
                        InfoRow(label: "BSSID", value: wifi.bssid)
                        InfoRow(label: "Channel", value: "\(wifi.channel)")
                        InfoRow(label: "Mode", value: wifi.phyMode)
                        if !wifi.countryCode.isEmpty {
                            InfoRow(label: "Country", value: wifi.countryCode)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // ── Interfaces
                SectionCard(title: "Network Interfaces") {
                    ForEach(scan.interfaces.filter { $0.isUp }) { iface in
                        VStack(spacing: 0) {
                            HStack(spacing: 10) {
                                Image(systemName: ifaceIcon(iface.type))
                                    .foregroundStyle(.blue).frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(iface.name)
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                        Text(iface.displayName)
                                            .font(.caption).foregroundStyle(.secondary)
                                        Text("UP")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Color.green.opacity(0.12))
                                            .clipShape(Capsule())
                                    }
                                    if let ip = iface.ipv4 { Text(ip).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary) }
                                    if let ip6 = iface.ipv6 { Text(ip6).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1) }
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Label(ByteCountFormatter.string(fromByteCount: iface.bytesReceived, countStyle: .file), systemImage: "arrow.down")
                                        .font(.system(size: 10)).foregroundStyle(.blue)
                                    Label(ByteCountFormatter.string(fromByteCount: iface.bytesSent, countStyle: .file), systemImage: "arrow.up")
                                        .font(.system(size: 10)).foregroundStyle(.orange)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            if iface.id != scan.interfaces.filter({ $0.isUp }).last?.id {
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)

                // ── DNS
                SectionCard(title: "DNS") {
                    InfoRow(label: "Check", value: scan.dns.resolvedOK ? "Resolved OK ✓" : "Failed ✗",
                            valueColor: scan.dns.resolvedOK ? .green : .red)
                    if let ms = scan.dns.latencyMs {
                        InfoRow(label: "Latency", value: String(format: "%.0f ms", ms))
                    }
                    if !scan.dns.servers.isEmpty {
                        InfoRow(label: "Servers", value: scan.dns.servers.prefix(3).joined(separator: ", "))
                    }
                    if !scan.dns.resolvedIPs.isEmpty {
                        InfoRow(label: "apple.com", value: scan.dns.resolvedIPs.prefix(2).joined(separator: ", "))
                    }
                }
                .padding(.horizontal, 16)

                // ── Active connections
                if !scan.activeConnections.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Active Connections (\(scan.activeConnectionCount))")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary).tracking(0.6)
                            .padding(.horizontal, 16)

                        VStack(spacing: 0) {
                            ForEach(scan.activeConnections.prefix(15)) { conn in
                                HStack(spacing: 8) {
                                    Text(conn.proto)
                                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 32)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(conn.remote)
                                            .font(.system(size: 11, design: .monospaced))
                                            .lineLimit(1)
                                        Text(conn.local)
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(conn.state)
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 5).padding(.vertical, 2)
                                        .background(Color.green.opacity(0.1))
                                        .clipShape(Capsule())
                                }
                                .padding(.horizontal, 16).padding(.vertical, 6)
                                if conn.id != scan.activeConnections.prefix(15).last?.id {
                                    Divider().padding(.leading, 16)
                                }
                            }
                        }
                        .background(Color(NSColor.controlBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                        .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func signalColor(_ rssi: Int) -> Color {
        rssi > -65 ? .green : rssi > -75 ? .orange : .red
    }
    private func ifaceIcon(_ type: InterfaceType) -> String {
        switch type {
        case .wifi:     return "wifi"
        case .ethernet: return "cable.connector"
        case .loopback: return "arrow.triangle.2.circlepath"
        case .other:    return "network"
        }
    }
}
*/

// MARK: - Reusable sub-components
struct SpeedCard: View {
    let label: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 18)).foregroundStyle(color)
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
/*
struct SectionCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary).tracking(0.6)
                .padding(.bottom, 6)
            VStack(spacing: 0) { content() }
                .background(Color(NSColor.controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
        }
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var valueColor: Color = .primary

    var body: some View {
        HStack {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 12, weight: .medium)).foregroundStyle(valueColor).monospacedDigit()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}
 */
// MARK: ── AI ASSISTANT ───────────────────────────────────────
struct AssistantResultView: View {
 
    @ObservedObject var vm: AssistantViewModel
 
    var body: some View {
        ZStack {
            mainContent
                .blur(radius: vm.showOnboarding ? 4 : 0)
                .disabled(vm.showOnboarding)
 
            if vm.showOnboarding {
                Color.black.opacity(0.3)
                    .ignoresSafeArea()
 
                OllamaOnboardingView(onComplete: {
                    vm.onboardingCompleted()
                })
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.3), radius: 24, y: 8)
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: vm.showOnboarding)
        .task { await vm.checkAvailability() }
    }
 
    // MARK: - Main content (chat or status)
 
    @ViewBuilder
    private var mainContent: some View {
        if vm.isCheckingOllama {
            checkingView
        } else if vm.isOllamaAvailable {
            chatView
        } else {
            notAvailableView
        }
    }
 
    // MARK: - Checking
 
    private var checkingView: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Checking Ollama...").foregroundStyle(.secondary).font(.subheadline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
 
    // MARK: - Chat view
 
    private var chatView: some View {
        VStack(spacing: 0) {
            // Messages
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(vm.messages) { msg in
                            ChatBubble(message: msg)
                                .id(msg.id)
                        }
                        if vm.isGenerating, let last = vm.messages.last, last.content.isEmpty {
                            TypingIndicator()
                        }
                    }
                    .padding(16)
                }
                .onChange(of: vm.messages.count) { _ in
                    if let last = vm.messages.last {
                        withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                }
            }
 
            Divider()
 
            // Input bar
            inputBar
        }
    }
 
    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField("Ask about your Mac...", text: $vm.inputText, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .onSubmit { vm.sendMessage() }
 
            Button {
                vm.sendMessage()
            } label: {
                Image(systemName: vm.isGenerating ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(vm.inputText.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Color.purple))
            }
            .buttonStyle(.plain)
            .disabled(vm.inputText.isEmpty || vm.isGenerating)
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor))
    }
 
    // MARK: - Not available (Ollama skipped or failed)
 
    private var notAvailableView: some View {
        VStack(spacing: 16) {
            Image(systemName: "brain.slash")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Ollama Not Running")
                .font(.title3.weight(.medium))
                .foregroundStyle(.secondary)
            Button("Setup AI Assistant") {
                vm.showOnboarding = true
            }
            .buttonStyle(.borderedProminent)
            .tint(.purple)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
 
// MARK: - Chat Bubble
 
struct ChatBubble: View {
    let message: ChatMessage
 
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.role == .assistant {
                Image(systemName: "brain.fill")
                    .font(.caption)
                    .foregroundStyle(.purple)
                    .frame(width: 24, height: 24)
                    .background(.purple.opacity(0.1), in: Circle())
            }
 
            Text(message.content.isEmpty ? " " : message.content)
                .font(.system(size: 13))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    message.role == .user
                        ? Color.purple.opacity(0.15)
                        : Color(NSColor.controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 12)
                )
                .frame(maxWidth: 380, alignment: message.role == .user ? .trailing : .leading)
 
            if message.role == .user {
                Image(systemName: "person.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
    }
}
 
// MARK: - Typing Indicator
 
struct TypingIndicator: View {
    @State private var phase = 0
 
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(.purple.opacity(0.6))
                    .frame(width: 6, height: 6)
                    .scaleEffect(phase == i ? 1.3 : 0.8)
                    .animation(
                        .easeInOut(duration: 0.4).repeatForever().delay(Double(i) * 0.15),
                        value: phase
                    )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .onAppear { phase = 1 }
    }
}
