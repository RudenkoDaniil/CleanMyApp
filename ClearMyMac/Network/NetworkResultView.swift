// NetworkResultView.swift
// Real-time network monitor — оновлення кожні 2 секунди.
// Додано: ping latency, throughput graph, VPN detection,
// per-process connections, gateway info, публічний IP.

import SwiftUI
import Network

// MARK: - NetworkMonitorViewModel

@MainActor
final class NetworkMonitorViewModel: ObservableObject {

    @Published var scan: NetworkScanResult
    @Published var pingMs: Double?         = nil
    @Published var pingHistory: [Double]   = []   // останні 30 значень для графіка
    @Published var downloadHistory: [Int64] = []
    @Published var uploadHistory: [Int64]   = []
    @Published var publicIP: String?        = nil
    @Published var vpnDetected: Bool        = false
    @Published var gatewayIP: String?       = nil
    @Published var isRefreshing: Bool       = false
    @Published var lastUpdated: Date        = Date()

    private var monitorTask: Task<Void, Never>?
    private let monitor = NetworkMonitor()

    init(initial: NetworkScanResult) {
        self.scan = initial
    }

    func startMonitoring() {
        // Публічний IP — один раз при старті
        Task { await fetchPublicIP() }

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

    func manualRefresh() {
        Task {
            isRefreshing = true
            scan = await monitor.fullScan()
            isRefreshing = false
            lastUpdated = Date()
        }
    }

    private func refresh() async {
        // Швидке оновлення: швидкість + ping паралельно
        async let speedScan  = monitor.fullScan()
        async let ping       = measurePing()
        async let gateway    = detectGateway()
        async let vpn        = detectVPN()

        let (newScan, pingVal, gw, isVPN) = await (speedScan, ping, gateway, vpn)

        scan        = newScan
        pingMs      = pingVal
        gatewayIP   = gw
        vpnDetected = isVPN
        lastUpdated = Date()

        // Оновлюємо історію (max 30 точок)
        appendHistory(value: pingVal ?? 0, to: &pingHistory)
        appendHistory(value: newScan.speed.downloadBytesPerSec, to: &downloadHistory)
        appendHistory(value: newScan.speed.uploadBytesPerSec, to: &uploadHistory)
    }

    private func appendHistory<T>(value: T, to arr: inout [T]) {
        arr.append(value)
        if arr.count > 30 { arr.removeFirst() }
    }

    private func measurePing() async -> Double? {
        // Ping через TCP connect до 8.8.8.8:53 — sandbox safe
        return await Task.detached {
            let start = Date()
            var addr = sockaddr_in()
            addr.sin_len    = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port   = (53 << 8 | 53 >> 8) // port 53 big-endian
            addr.sin_addr.s_addr = inet_addr("8.8.8.8")

            let sock = socket(AF_INET, SOCK_STREAM, 0)
            guard sock >= 0 else { return nil }
            defer { close(sock) }

            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            let result = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard result == 0 else { return nil }
            return Date().timeIntervalSince(start) * 1000
        }.value
    }

    private func fetchPublicIP() async {
        // Кілька fallback джерел
        let urls = [
            "https://api.ipify.org",
            "https://icanhazip.com",
            "https://ident.me"
        ]
        for urlStr in urls {
            guard let url = URL(string: urlStr),
                  let (data, _) = try? await URLSession.shared.data(from: url),
                  let ip = String(data: data, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !ip.isEmpty, ip.count < 50
            else { continue }
            publicIP = ip
            return
        }
    }

    private func detectGateway() async -> String? {
        return await Task.detached {
            let out = await self.shell("/sbin/route", ["-n", "get", "default"])
            for line in out.components(separatedBy: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("gateway:") {
                    return t.replacingOccurrences(of: "gateway:", with: "")
                           .trimmingCharacters(in: .whitespaces)
                }
            }
            return nil
        }.value
    }

    private func detectVPN() async -> Bool {
        // VPN = є utun* інтерфейс з IP (не loopback)
        let interfaces = monitor.readInterfaces()
        return interfaces.contains { iface in
            iface.name.hasPrefix("utun") && iface.ipv4 != nil
        }
    }

    private func shell(_ path: String, _ args: [String]) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if p.isRunning { p.terminate() }
        }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

// MARK: - NetworkResultView

struct NetworkResultView: View {
    let scan: NetworkScanResult
    @StateObject private var vm: NetworkMonitorViewModel

    init(scan: NetworkScanResult) {
        self.scan = scan
        self._vm = StateObject(wrappedValue: NetworkMonitorViewModel(initial: scan))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                // ── Status Header
                statusHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                // ── Live metrics row
                if vm.scan.isConnected {
                    liveMetricsRow
                        .padding(.horizontal, 16)
                }

                // ── Throughput graph
                if vm.scan.isConnected && (vm.downloadHistory.count > 2 || vm.uploadHistory.count > 2) {
                    throughputGraph
                        .padding(.horizontal, 16)
                }

                // ── Wi-Fi
                if let wifi = vm.scan.wifi {
                    wifiSection(wifi)
                        .padding(.horizontal, 16)
                }

                // ── Connection Quality
                if vm.scan.isConnected {
                    connectionQualitySection
                        .padding(.horizontal, 16)
                }

                // ── Interfaces
                interfacesSection
                    .padding(.horizontal, 16)

                // ── DNS
                dnsSection
                    .padding(.horizontal, 16)

                // ── Active connections
                if !vm.scan.activeConnections.isEmpty {
                    connectionsSection
                        .padding(.horizontal, 16)
                }

                // Last updated
                HStack {
                    Spacer()
                    Text("Updated \(vm.lastUpdated.formatted(date: .omitted, time: .standard))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .onAppear { vm.startMonitoring() }
        .onDisappear { vm.stopMonitoring() }
    }

    // MARK: - Status Header

    private var statusHeader: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(vm.scan.isConnected ? Color.green.opacity(0.15) : Color.red.opacity(0.15))
                    .frame(width: 52, height: 52)
                Image(systemName: vm.scan.isConnected ? "network" : "network.slash")
                    .font(.system(size: 24))
                    .foregroundStyle(vm.scan.isConnected ? .green : .red)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(vm.scan.isConnected ? "Connected" : "No Connection")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(vm.scan.isConnected ? .green : .red)
                    if vm.vpnDetected {
                        Label("VPN", systemImage: "lock.shield.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.blue.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                HStack(spacing: 6) {
                    Text("\(vm.scan.primaryInterface) · \(vm.scan.primaryType.rawValue)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let pub = vm.publicIP {
                        Text("·").foregroundStyle(.tertiary)
                        Text(pub)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                if let gw = vm.gatewayIP {
                    Text("Gateway: \(gw)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer()

            // Live dot + refresh
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Circle().fill(.green).frame(width: 6, height: 6)
                    Text("Live").font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    vm.manualRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .rotationEffect(.degrees(vm.isRefreshing ? 360 : 0))
                .animation(vm.isRefreshing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default,
                           value: vm.isRefreshing)
            }
        }
    }

    // MARK: - Live Metrics Row

    private var liveMetricsRow: some View {
        HStack(spacing: 10) {
            NetMetricCard(
                title: "Download",
                value: vm.scan.speed.downloadFormatted,
                icon: "arrow.down.circle.fill",
                color: .blue
            )
            NetMetricCard(
                title: "Upload",
                value: vm.scan.speed.uploadFormatted,
                icon: "arrow.up.circle.fill",
                color: .orange
            )
            if let ping = vm.pingMs {
                NetMetricCard(
                    title: "Latency",
                    value: String(format: "%.0f ms", ping),
                    icon: "clock.arrow.circlepath",
                    color: ping < 30 ? .green : ping < 80 ? .orange : .red
                )
            }
            NetMetricCard(
                title: "Connections",
                value: "\(vm.scan.activeConnectionCount)",
                icon: "point.3.connected.trianglepath.dotted",
                color: .purple
            )
        }
    }

    // MARK: - Throughput Graph

    private var throughputGraph: some View {
        SectionCard(title: "Throughput (last 60s)") {
            VStack(spacing: 8) {
                MiniLineGraph(
                    values: vm.downloadHistory.map { Double($0) },
                    color: .blue,
                    label: "↓ Download"
                )
                MiniLineGraph(
                    values: vm.uploadHistory.map { Double($0) },
                    color: .orange,
                    label: "↑ Upload"
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Connection Quality

    private var connectionQualitySection: some View {
        SectionCard(title: "Connection Quality") {
            VStack(spacing: 0) {
                if let ping = vm.pingMs {
                    qualityRow(
                        label: "Latency",
                        value: String(format: "%.0f ms", ping),
                        rating: ping < 30 ? "Excellent" : ping < 80 ? "Good" : ping < 150 ? "Fair" : "Poor",
                        color: ping < 30 ? .green : ping < 80 ? .blue : ping < 150 ? .orange : .red
                    )
                    Divider().padding(.leading, 16)
                }
                qualityRow(
                    label: "DNS",
                    value: vm.scan.dns.resolvedOK ? "OK" : "Failed",
                    rating: vm.scan.dns.resolvedOK ? "Resolved" : "Issue",
                    color: vm.scan.dns.resolvedOK ? .green : .red
                )
                if let dnsMs = vm.scan.dns.latencyMs {
                    Divider().padding(.leading, 16)
                    qualityRow(
                        label: "DNS Latency",
                        value: String(format: "%.0f ms", dnsMs),
                        rating: dnsMs < 50 ? "Fast" : dnsMs < 150 ? "Normal" : "Slow",
                        color: dnsMs < 50 ? .green : dnsMs < 150 ? .blue : .orange
                    )
                }
                if vm.vpnDetected {
                    Divider().padding(.leading, 16)
                    qualityRow(label: "VPN", value: "Active", rating: "Encrypted", color: .blue)
                }
            }
        }
    }

    private func qualityRow(label: String, value: String, rating: String, color: Color) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 13, weight: .medium).monospacedDigit())
            Text(rating)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(color.opacity(0.1))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    // MARK: - Wi-Fi Section

    private func wifiSection(_ wifi: WiFiDetails) -> some View {
        SectionCard(title: "Wi-Fi") {
            VStack(spacing: 0) {
                // Signal strength visual
                HStack {
                    Text("Signal").font(.system(size: 13)).foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 3) {
                        ForEach(1...4, id: \.self) { bar in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(bar <= wifi.signalBars
                                    ? signalColor(wifi.rssi)
                                    : Color.secondary.opacity(0.2))
                                .frame(width: 6, height: CGFloat(bar) * 5 + 4)
                        }
                    }
                    Text("\(wifi.rssi) dBm · \(wifi.signalQuality)")
                        .font(.system(size: 12)).foregroundStyle(signalColor(wifi.rssi))
                        .padding(.leading, 6)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)

                Divider().padding(.leading, 16)
                InfoRow(label: "Network",  value: wifi.ssid)
                Divider().padding(.leading, 16)
                InfoRow(label: "BSSID",    value: wifi.bssid.isEmpty ? "—" : wifi.bssid)
                Divider().padding(.leading, 16)
                InfoRow(label: "Channel",  value: wifi.channel > 0 ? "\(wifi.channel)" : "—")
                Divider().padding(.leading, 16)
                InfoRow(label: "Mode",     value: wifi.phyMode.isEmpty ? "—" : wifi.phyMode)
                if !wifi.countryCode.isEmpty {
                    Divider().padding(.leading, 16)
                    InfoRow(label: "Country", value: wifi.countryCode)
                }
            }
        }
    }

    // MARK: - Interfaces Section

    private var interfacesSection: some View {
        SectionCard(title: "Network Interfaces") {
            ForEach(vm.scan.interfaces.filter { $0.isUp }) { iface in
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
                            if let ip = iface.ipv4 {
                                Text(ip).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            }
                            if let ip6 = iface.ipv6 {
                                Text(ip6).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary).lineLimit(1)
                            }
                            if let mac = iface.macAddress {
                                Text(mac).font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                            }
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Label(ByteCountFormatter.string(fromByteCount: iface.bytesReceived, countStyle: .file),
                                  systemImage: "arrow.down")
                                .font(.system(size: 10)).foregroundStyle(.blue)
                            Label(ByteCountFormatter.string(fromByteCount: iface.bytesSent, countStyle: .file),
                                  systemImage: "arrow.up")
                                .font(.system(size: 10)).foregroundStyle(.orange)
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    if iface.id != vm.scan.interfaces.filter({ $0.isUp }).last?.id {
                        Divider().padding(.leading, 16)
                    }
                }
            }
        }
    }

    // MARK: - DNS Section

    private var dnsSection: some View {
        SectionCard(title: "DNS") {
            VStack(spacing: 0) {
                InfoRow(label: "Status",
                        value: vm.scan.dns.resolvedOK ? "Resolved ✓" : "Failed ✗",
                        valueColor: vm.scan.dns.resolvedOK ? .green : .red)
                if let ms = vm.scan.dns.latencyMs {
                    Divider().padding(.leading, 16)
                    InfoRow(label: "Latency", value: String(format: "%.0f ms", ms))
                }
                if !vm.scan.dns.servers.isEmpty {
                    Divider().padding(.leading, 16)
                    InfoRow(label: "Servers", value: vm.scan.dns.servers.prefix(3).joined(separator: ", "))
                }
                if !vm.scan.dns.resolvedIPs.isEmpty {
                    Divider().padding(.leading, 16)
                    InfoRow(label: "apple.com", value: vm.scan.dns.resolvedIPs.prefix(2).joined(separator: ", "))
                }
            }
        }
    }

    // MARK: - Active Connections

    private var connectionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ACTIVE CONNECTIONS (\(vm.scan.activeConnectionCount))")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary).tracking(0.6)

            VStack(spacing: 0) {
                ForEach(vm.scan.activeConnections.prefix(15)) { conn in
                    HStack(spacing: 8) {
                        Text(conn.proto)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary).frame(width: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(conn.remote)
                                .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                            Text(conn.local)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.tertiary).lineLimit(1)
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
                    if conn.id != vm.scan.activeConnections.prefix(15).last?.id {
                        Divider().padding(.leading, 16)
                    }
                }
            }
            .background(Color(NSColor.controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
        }
    }

    // MARK: - Helpers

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

// MARK: - MiniLineGraph

struct MiniLineGraph: View {
    let values: [Double]
    let color: Color
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(color)
                Spacer()
                if let last = values.last {
                    Text(formatBps(last))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            GeometryReader { geo in
                if values.count > 1 {
                    let maxVal = max(values.max() ?? 1, 1)
                    let w = geo.size.width / CGFloat(max(values.count - 1, 1))
                    let h = geo.size.height

                    Path { path in
                        for (i, v) in values.enumerated() {
                            let x = CGFloat(i) * w
                            let y = h - (CGFloat(v) / CGFloat(maxVal)) * h
                            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))

                    // Fill under curve
                    Path { path in
                        for (i, v) in values.enumerated() {
                            let x = CGFloat(i) * w
                            let y = h - (CGFloat(v) / CGFloat(maxVal)) * h
                            if i == 0 { path.move(to: CGPoint(x: x, y: h)); path.addLine(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        path.addLine(to: CGPoint(x: CGFloat(values.count - 1) * w, y: h))
                        path.closeSubpath()
                    }
                    .fill(color.opacity(0.1))
                }
            }
            .frame(height: 36)
        }
    }

    private func formatBps(_ bps: Double) -> String {
        if bps > 1_000_000 { return String(format: "%.1f MB/s", bps / 1_000_000) }
        if bps > 1_000     { return String(format: "%.0f KB/s", bps / 1_000) }
        return String(format: "%.0f B/s", bps)
    }
}

// MARK: - NetMetricCard

struct NetMetricCard: View {
    let title: String
    let value: String
    let icon: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11)).foregroundStyle(color)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
                .foregroundStyle(color)
                .contentTransition(.numericText())
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .animation(.easeInOut(duration: 0.3), value: value)
    }
}

// MARK: - SectionCard + InfoRow (shared helpers)

struct SectionCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .tracking(0.6)

            VStack(spacing: 0) {
                content()
            }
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
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }
}
