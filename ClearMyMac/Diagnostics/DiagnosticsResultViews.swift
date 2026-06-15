// DiagnosticsResultViews.swift
// Views для категорії Diagnostics.

import SwiftUI

// MARK: - BootTimeResultView

struct BootTimeResultView: View {
    let output: BootTimeOutput

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                // Header stats
                HStack(spacing: 12) {
                    diagStat("Boot Time", output.totalFormatted,
                             icon: "timer", color: bootTimeColor)
                    diagStat("Kernel", String(format: "%.1fs", output.kernelBootTime),
                             icon: "cpu", color: .blue)
                    diagStat("Last Reboot",
                             output.lastBootDate.formatted(date: .abbreviated, time: .shortened),
                             icon: "clock", color: .secondary)
                    diagStat("Recent Boots", "\(output.recentBoots.count)",
                             icon: "arrow.clockwise", color: .secondary)
                }
                .padding(.horizontal, 16).padding(.top, 16)

                // Boot time bar
                VStack(alignment: .leading, spacing: 6) {
                    Text("BOOT TIME BREAKDOWN")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary).tracking(0.8)
                        .padding(.horizontal, 16)

                    VStack(spacing: 8) {
                        bootBar("Kernel", output.kernelBootTime, output.totalBootTime, .blue)
                        bootBar("User Space", output.totalBootTime - output.kernelBootTime,
                                output.totalBootTime, .purple)
                    }
                    .padding(12)
                    .background(Color(NSColor.controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
                }

                // Slow items
                if !output.slowItems.isEmpty {
                    diagSection(title: "SLOW STARTUP ITEMS") {
                        ForEach(Array(output.slowItems.prefix(15).enumerated()), id: \.element.id) { idx, item in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack(spacing: 12) {
                                Image(systemName: categoryIcon(item.category))
                                    .foregroundStyle(.secondary).frame(width: 20)
                                Text(item.name)
                                    .font(.system(size: 12, design: .monospaced)).lineLimit(1)
                                Spacer()
                                if item.duration > 0 {
                                    Text(item.durationFormatted)
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(item.duration > 2 ? .red : item.duration > 1 ? .orange : .secondary)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // Recent boots
                if !output.recentBoots.isEmpty {
                    diagSection(title: "RECENT BOOTS") {
                        ForEach(Array(output.recentBoots.prefix(5).enumerated()), id: \.element.id) { idx, boot in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack {
                                Image(systemName: "arrow.clockwise").foregroundStyle(.secondary).frame(width: 20)
                                Text(boot.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                                Spacer()
                                Text(boot.durationFormatted)
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(boot.duration > 30 ? .orange : .green)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                Spacer(minLength: 20)
            }
        }
    }

    private var bootTimeColor: Color {
        output.totalBootTime > 60 ? .red : output.totalBootTime > 30 ? .orange : .green
    }

    private func bootBar(_ label: String, _ value: TimeInterval, _ total: TimeInterval, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .leading)
            GeometryReader { geo in
                let fraction = total > 0 ? CGFloat(value / total) : 0
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.15))
                    RoundedRectangle(cornerRadius: 3).fill(color)
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 8)
            Text(String(format: "%.1fs", value))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(color).frame(width: 50, alignment: .trailing)
        }
    }

    private func categoryIcon(_ cat: String) -> String {
        switch cat {
        case "kernel":  return "cpu"
        case "system":  return "gearshape"
        case "launchd": return "play.circle"
        default:        return "app.fill"
        }
    }
}

// MARK: - EnergyResultView

struct EnergyResultView: View {
    let output: EnergyOutput

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                HStack(spacing: 12) {
                    diagStat("Top Apps", "\(output.topEnergyApps.count)",
                             icon: "bolt.fill", color: .yellow)
                    diagStat("Wake Events", "\(output.totalWakesLastWeek)",
                             icon: "moon.zzz", color: .indigo)
                    diagStat("Avg/Night", String(format: "%.1f", output.avgWakesPerNight),
                             icon: "chart.bar", color: .blue)
                }
                .padding(.horizontal, 16).padding(.top, 16)

                // Top energy apps
                if !output.topEnergyApps.isEmpty {
                    diagSection(title: "TOP ENERGY CONSUMERS") {
                        ForEach(Array(output.topEnergyApps.prefix(10).enumerated()), id: \.element.id) { idx, app in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack(spacing: 12) {
                                Image(systemName: "bolt.fill")
                                    .foregroundStyle(impactColor(app.impactLevel))
                                    .frame(width: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(app.name).font(.system(size: 13, weight: .medium))
                                    if app.wakeCount > 0 {
                                        Text("\(app.wakeCount) wake events")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if app.avgEnergyImpact > 0 {
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(String(format: "%.0f", app.avgEnergyImpact))
                                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(impactColor(app.impactLevel))
                                        Text("impact")
                                            .font(.caption2).foregroundStyle(.tertiary)
                                    }
                                }
                                Text(app.impactLevel.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(impactColor(app.impactLevel))
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(impactColor(app.impactLevel).opacity(0.1))
                                    .clipShape(Capsule())
                            }
                            .padding(.horizontal, 16).padding(.vertical, 9)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // Wake reasons
                if !output.wakeReasons.isEmpty {
                    diagSection(title: "WAKE REASONS (last week)") {
                        ForEach(Array(output.wakeReasons.prefix(12).enumerated()), id: \.element.id) { idx, wake in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack(spacing: 10) {
                                Image(systemName: wake.sourceIcon)
                                    .foregroundStyle(.secondary).frame(width: 20)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(wake.reason)
                                        .font(.system(size: 11)).lineLimit(1)
                                    Text(wake.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2).foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Text(wake.source.capitalized)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 7)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // Recommendations
                if !output.batterySaverRecommendations.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("RECOMMENDATIONS")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary).tracking(0.8)
                            .padding(.horizontal, 16)
                        ForEach(output.batterySaverRecommendations, id: \.self) { rec in
                            HStack(spacing: 8) {
                                Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                                Text(rec).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.yellow.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .padding(.horizontal, 16)
                        }
                    }
                }

                Spacer(minLength: 20)
            }
        }
    }

    private func impactColor(_ level: EnergyImpact) -> Color {
        switch level { case .high: return .red; case .medium: return .orange; case .low: return .green }
    }
}

// MARK: - SuspiciousProcessResultView

struct SuspiciousProcessResultView: View {
    let output: SuspiciousProcessOutput
    @State private var selectedRisk: RiskLevel? = nil

    private var displayed: [SuspiciousProcess] {
        guard let risk = selectedRisk else { return output.processes }
        return output.processes.filter { $0.riskLevel == risk }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    diagStat("Scanned", "\(output.totalScanned)",
                             icon: "magnifyingglass", color: .secondary)
                    diagStat("Unsigned", "\(output.unsignedCount)",
                             icon: "signature", color: output.unsignedCount > 0 ? .red : .green)
                    diagStat("Network", "\(output.networkListeningCount)",
                             icon: "network", color: output.networkListeningCount > 0 ? .orange : .green)
                    diagStat("Flagged", "\(output.processes.count)",
                             icon: "flag.fill", color: output.processes.isEmpty ? .green : .orange)
                }

                // Risk filter
                HStack(spacing: 8) {
                    riskFilter(nil, "All")
                    riskFilter(.high, "High")
                    riskFilter(.medium, "Medium")
                    riskFilter(.low, "Low")
                }
            }
            .padding(16)

            Divider()

            if output.processes.isEmpty {
                diagEmptyView(icon: "shield.checkmark", text: "No suspicious processes found\nAll running processes appear legitimate")
            } else {
                List(displayed) { proc in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(riskColor(proc.riskLevel).opacity(0.12))
                                    .frame(width: 32, height: 32)
                                Image(systemName: "terminal")
                                    .foregroundStyle(riskColor(proc.riskLevel))
                                    .font(.system(size: 13))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(proc.name).font(.system(size: 13, weight: .medium))
                                    Text("PID \(proc.pid)")
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.1))
                                        .clipShape(Capsule())
                                }
                                Text(proc.path.isEmpty ? "Unknown path" : proc.path)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.tertiary).lineLimit(1)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                riskBadge(proc.riskLevel)
                                if !proc.isSigned {
                                    Text("Unsigned")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.red)
                                } else if let by = proc.signedBy {
                                    Text(by.prefix(20))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        ForEach(proc.suspicionReasons, id: \.self) { reason in
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9)).foregroundStyle(.orange)
                                Text(reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            }
        }
    }

    private func riskFilter(_ risk: RiskLevel?, _ label: String) -> some View {
        let isSelected = selectedRisk == risk
        return Button { selectedRisk = risk } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? .white : .primary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(isSelected ? Color.orange : Color.secondary.opacity(0.15))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func riskColor(_ r: RiskLevel) -> Color {
        switch r { case .high: return .red; case .medium: return .orange; case .low: return .secondary }
    }

    private func riskBadge(_ r: RiskLevel) -> some View {
        Text(r.rawValue)
            .font(.caption2.weight(.bold))
            .foregroundStyle(riskColor(r))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(riskColor(r).opacity(0.1))
            .clipShape(Capsule())
    }
}

// MARK: - LoginItemsAuditResultView

struct LoginItemsAuditResultView: View {
    let audits: [LoginItemAudit]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                let highRisk = audits.filter { $0.riskLevel == .high }.count
                let unsigned = audits.filter { !$0.isSigned }.count
                diagStat("Total Items", "\(audits.count)", icon: "list.bullet", color: .secondary)
                diagStat("High Risk", "\(highRisk)", icon: "exclamationmark.shield", color: highRisk > 0 ? .red : .green)
                diagStat("Unsigned", "\(unsigned)", icon: "signature", color: unsigned > 0 ? .orange : .green)
            }
            .padding(16)

            Divider()

            if audits.isEmpty {
                diagEmptyView(icon: "checkmark.shield", text: "No login items found")
            } else {
                List(audits) { item in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(riskColor(item.riskLevel).opacity(0.12))
                                .frame(width: 32, height: 32)
                            Image(systemName: item.isSigned ? "checkmark.seal.fill" : "xmark.seal.fill")
                                .foregroundStyle(item.isSigned ? .green : .red)
                                .font(.system(size: 14))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(item.path)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary).lineLimit(1)
                            if !item.riskReasons.isEmpty {
                                Text(item.riskReasons.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(riskColor(item.riskLevel))
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            riskBadge(item.riskLevel)
                            Text(item.isEnabled ? "Enabled" : "Disabled")
                                .font(.caption2)
                                .foregroundStyle(item.isEnabled ? .primary : .secondary)
                            if let by = item.signedBy {
                                Text(by.prefix(20))
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            }
        }
    }

    private func riskColor(_ r: RiskLevel) -> Color {
        switch r { case .high: return .red; case .medium: return .orange; case .low: return .green }
    }
    private func riskBadge(_ r: RiskLevel) -> some View {
        Text(r.rawValue)
            .font(.caption2.weight(.bold)).foregroundStyle(riskColor(r))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(riskColor(r).opacity(0.1)).clipShape(Capsule())
    }
}

// MARK: - OpenPortsResultView

struct OpenPortsResultView: View {
    let output: OpenPortsOutput
    @State private var showAll = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                diagStat("Listening", "\(output.listeningCount)",
                         icon: "ear", color: .orange)
                diagStat("Established", "\(output.establishedCount)",
                         icon: "point.3.connected.trianglepath.dotted", color: .blue)
                diagStat("Suspicious", "\(output.suspiciousPorts.count)",
                         icon: "exclamationmark.triangle", color: output.suspiciousPorts.isEmpty ? .green : .red)
            }
            .padding(16)

            if !output.suspiciousPorts.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text("\(output.suspiciousPorts.count) suspicious port(s) detected")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08))
                .padding(.horizontal, 16)
            }

            Divider()

            let displayed = showAll ? output.ports : Array(output.ports.prefix(30))

            List(displayed) { port in
                HStack(spacing: 10) {
                    Text(port.proto)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(port.proto == "TCP" ? Color.blue : Color.orange)
                        .clipShape(Capsule())
                        .frame(width: 36)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("\(port.port)")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            Text(port.serviceDescription)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(port.processName)
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }

                    Spacer()

                    Text(port.state)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(port.state == "LISTEN" ? .orange : .green)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((port.state == "LISTEN" ? Color.orange : Color.green).opacity(0.1))
                        .clipShape(Capsule())
                }
                .padding(.vertical, 2)
            }
            .listStyle(.plain)

            if output.ports.count > 30 {
                Button(showAll ? "Show fewer" : "Show all \(output.ports.count) ports") {
                    showAll.toggle()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.blue)
                .padding(8)
            }
        }
    }
}

// MARK: - DiskIOResultView

struct DiskIOResultView: View {
    let output: DiskIOOutput

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                diagStat("Total Read", output.totalReadFormatted,
                         icon: "arrow.down.circle", color: .blue)
                diagStat("Total Write", output.totalWriteFormatted,
                         icon: "arrow.up.circle", color: .orange)
                diagStat("Active Processes", "\(output.processes.count)",
                         icon: "square.stack.3d.up", color: .secondary)
            }
            .padding(16)

            Divider()

            if output.processes.isEmpty {
                diagEmptyView(icon: "internaldrive", text: "No significant disk I/O detected")
            } else {
                List(output.processes) { proc in
                    HStack(spacing: 12) {
                        Image(systemName: "app.fill")
                            .foregroundStyle(.secondary).frame(width: 20)
                        Text(proc.name)
                            .font(.system(size: 13, weight: .medium))

                        Spacer()

                        // I/O bars
                        VStack(alignment: .trailing, spacing: 3) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 9)).foregroundStyle(.blue)
                                Text(proc.readFormatted)
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.blue)
                            }
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 9)).foregroundStyle(.orange)
                                Text(proc.writeFormatted)
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.orange)
                            }
                        }

                        // Total bar
                        let maxIO = (output.processes.first.map { $0.readBytesPerSec + $0.writeBytesPerSec } ?? 1)
                        let fraction = maxIO > 0
                            ? CGFloat(proc.readBytesPerSec + proc.writeBytesPerSec) / CGFloat(maxIO)
                            : 0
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
}

// MARK: - Shared helpers

private func diagStat(_ title: String, _ value: String, icon: String, color: Color) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10)).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        Text(value)
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .lineLimit(1)
    }
    .padding(10)
    .background(color.opacity(0.08))
    .clipShape(RoundedRectangle(cornerRadius: 8))
}

private func diagSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary).tracking(0.7)
        VStack(spacing: 0) { content() }
            .background(Color(NSColor.controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
    }
}

private func diagEmptyView(icon: String, text: String) -> some View {
    VStack(spacing: 12) {
        Spacer()
        Image(systemName: icon).font(.system(size: 36)).foregroundStyle(.secondary)
        Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
}

// MARK: - ScanResultData additions (додати до існуючого enum)
// case bootTime(output: BootTimeOutput)
// case energy(output: EnergyOutput)
// case suspiciousProcesses(output: SuspiciousProcessOutput)
// case loginItemsAudit(audits: [LoginItemAudit])
// case openPorts(output: OpenPortsOutput)
// case diskIO(output: DiskIOOutput)
