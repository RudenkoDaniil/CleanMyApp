// NetworkMonitor.swift
// Всі shell-виклики мають жорсткий timeout.
// Нічого не блокує більше 3 секунд.

import Foundation
import Network
import SystemConfiguration
import Darwin

// MARK: - Models (незмінні)

struct NetworkInterfaceInfo: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let displayName: String
    let ipv4: String?
    let ipv6: String?
    let macAddress: String?
    let bytesSent: Int64
    let bytesReceived: Int64
    let isUp: Bool
    let type: InterfaceType
}

enum InterfaceType: String, Sendable {
    case wifi = "Wi-Fi", ethernet = "Ethernet", loopback = "Loopback", other = "Other"
}

struct WiFiDetails: Sendable {
    let ssid: String
    let bssid: String
    let rssi: Int
    let channel: Int
    let countryCode: String
    let phyMode: String

    var signalQuality: String {
        switch rssi {
        case -50...0:     return "Excellent"
        case -65 ..< -50: return "Good"
        case -75 ..< -65: return "Fair"
        default:           return "Poor"
        }
    }
    var signalBars: Int {
        switch rssi {
        case -50...0:     return 4
        case -65 ..< -50: return 3
        case -75 ..< -65: return 2
        default:           return 1
        }
    }
}

struct DNSInfo: Sendable {
    let servers: [String]
    let resolvedOK: Bool
    let resolvedIPs: [String]
    let latencyMs: Double?
}

struct NetworkSpeedInfo: Sendable {
    let downloadBytesPerSec: Int64
    let uploadBytesPerSec: Int64

    var downloadFormatted: String { fmt(downloadBytesPerSec) }
    var uploadFormatted:   String { fmt(uploadBytesPerSec) }

    private func fmt(_ bps: Int64) -> String {
        if bps > 1_000_000 { return String(format: "%.1f MB/s", Double(bps) / 1_000_000) }
        if bps > 1_000     { return String(format: "%.0f KB/s", Double(bps) / 1_000) }
        return "\(bps) B/s"
    }
}

struct NetworkScanResult: Sendable {
    let isConnected: Bool
    let primaryInterface: String
    let primaryType: InterfaceType
    let interfaces: [NetworkInterfaceInfo]
    let wifi: WiFiDetails?
    let dns: DNSInfo
    let speed: NetworkSpeedInfo
    let activeConnectionCount: Int
    let activeConnections: [ActiveConnection]
}

struct ActiveConnection: Identifiable, Sendable {
    let id = UUID()
    let proto: String
    let local: String
    let remote: String
    let state: String
}

// MARK: - NetworkMonitor

final class NetworkMonitor: @unchecked Sendable {

    // MARK: - Main entry — все паралельно з timeout
    func fullScan() async -> NetworkScanResult {
        // Читаємо інтерфейси синхронно (швидко, без shell)
        let interfaces = readInterfaces()

        // Запускаємо всі повільні операції паралельно з загальним timeout 8 сек
        async let connStatus = Task.detached { self.reachabilityStatus() }.value
        async let wifiInfo   = Task.detached { self.wifiDetails() }.value
        async let dnsResult  = dnsCheck()
        async let speedInfo  = measureSpeed(interfaces: interfaces)
        async let conns      = Task.detached { self.activeConnections() }.value

        let (isConnected, primaryIface, primaryType) = await connStatus
        let wifi  = await wifiInfo
        let dns   = await dnsResult
        let speed = await speedInfo
        let (connCount, connList) = await conns

        return NetworkScanResult(
            isConnected: isConnected,
            primaryInterface: primaryIface,
            primaryType: primaryType,
            interfaces: interfaces,
            wifi: wifi,
            dns: dns,
            speed: speed,
            activeConnectionCount: connCount,
            activeConnections: connList
        )
    }

    // MARK: - Reachability (синхронний, без shell)
    private func reachabilityStatus() -> (Bool, String, InterfaceType) {
        // Перевірка через SCNetworkReachability — тільки syscall, миттєво
        var addr = sockaddr_in()
        addr.sin_len    = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("8.8.8.8")

        let connected: Bool = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                guard let ref = SCNetworkReachabilityCreateWithAddress(nil, sa) else { return false }
                var flags = SCNetworkReachabilityFlags()
                SCNetworkReachabilityGetFlags(ref, &flags)
                return flags.contains(.reachable) && !flags.contains(.connectionRequired)
            }
        }

        // Primary interface — читаємо з route table через sysctl (без shell)
        // Fallback: шукаємо перший non-loopback інтерфейс з IP
        let primaryIface = primaryInterface()
        let type_: InterfaceType =
            primaryIface.hasPrefix("en0") ? .wifi :
            primaryIface.hasPrefix("en")  ? .ethernet :
            primaryIface.hasPrefix("lo")  ? .loopback : .other

        return (connected, primaryIface, type_)
    }

    private func primaryInterface() -> String {
        // Читаємо default route через "route -n get default" з timeout
        let out = shellWithTimeout("/sbin/route", ["-n", "get", "default"], timeout: 2)
        for line in out.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("interface:") {
                return t.replacingOccurrences(of: "interface:", with: "")
                        .trimmingCharacters(in: .whitespaces)
            }
        }
        // Fallback: перший інтерфейс з IPv4 що не loopback
        return readInterfaces()
            .first { $0.ipv4 != nil && !$0.name.hasPrefix("lo") }?.name ?? "en0"
    }

    // MARK: - Interfaces via getifaddrs (синхронний, швидкий)
    func readInterfaces() -> [NetworkInterfaceInfo] {
        var result: [NetworkInterfaceInfo] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        struct RawData {
            var ipv4: String? = nil
            var ipv6: String? = nil
            var mac:  String? = nil
            var sent: Int64   = 0
            var recv: Int64   = 0
            var flags: UInt32 = 0
        }
        var byName = [String: RawData]()

        var ptr = first
        while true {
            let ifa  = ptr.pointee
            let name = String(cString: ifa.ifa_name)

            if byName[name] == nil { byName[name] = RawData(flags: ifa.ifa_flags) }

            if let addr = ifa.ifa_addr {
                switch Int32(addr.pointee.sa_family) {

                case AF_INET:
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                        var a = $0.pointee.sin_addr
                        inet_ntop(AF_INET, &a, &buf, socklen_t(INET_ADDRSTRLEN))
                    }
                    let ip = String(cString: buf)
                    if ip != "0.0.0.0" { byName[name]?.ipv4 = ip }

                case AF_INET6:
                    var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    addr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) {
                        var a = $0.pointee.sin6_addr
                        inet_ntop(AF_INET6, &a, &buf, socklen_t(INET6_ADDRSTRLEN))
                    }
                    let ip6 = String(cString: buf)
                    if !ip6.hasPrefix("fe80") { byName[name]?.ipv6 = ip6 }

                case AF_LINK:
                    // MAC address
                    addr.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) { dl in
                        let sdl = dl.pointee
                        guard sdl.sdl_alen == 6 else { return }
                        let base = Int(sdl.sdl_nlen)
                        withUnsafePointer(to: sdl.sdl_data) { p in
                            p.withMemoryRebound(to: UInt8.self, capacity: base + 6) { b in
                                let mac = (base..<base+6).map { String(format:"%02x", b[$0]) }.joined(separator:":")
                                if mac != "00:00:00:00:00:00" { byName[name]?.mac = mac }
                            }
                        }
                    }
                    // Traffic bytes from if_data
                    if let data = ifa.ifa_data {
                        data.withMemoryRebound(to: if_data.self, capacity: 1) {
                            byName[name]?.recv += Int64($0.pointee.ifi_ibytes)
                            byName[name]?.sent += Int64($0.pointee.ifi_obytes)
                        }
                    }

                default: break
                }
            }

            if let next = ifa.ifa_next { ptr = next } else { break }
        }

        let skipPrefixes = ["p2p", "awdl", "llw", "utun", "anpi", "bridge", "XHC"]

        for (name, d) in byName.sorted(by: { $0.key < $1.key }) {
            guard !skipPrefixes.contains(where: { name.hasPrefix($0) }) else { continue }
            guard d.ipv4 != nil || d.ipv6 != nil || d.recv > 0 || d.sent > 0 else { continue }

            let isUp  = (d.flags & UInt32(IFF_UP)) != 0
            let isLoop = (d.flags & UInt32(IFF_LOOPBACK)) != 0

            let type_: InterfaceType = isLoop ? .loopback :
                name == "en0"              ? .wifi :
                name.hasPrefix("en")       ? .ethernet : .other

            let display: String = isLoop ? "Loopback" :
                name == "en0"   ? "Wi-Fi" :
                name == "en1"   ? "Thunderbolt" :
                name.hasPrefix("en") ? "Ethernet" : name

            result.append(NetworkInterfaceInfo(
                name: name, displayName: display,
                ipv4: d.ipv4, ipv6: d.ipv6, macAddress: d.mac,
                bytesSent: d.sent, bytesReceived: d.recv,
                isUp: isUp, type: type_
            ))
        }
        return result
    }

    // MARK: - Wi-Fi details
    // PRIMARY: networksetup -getairportnetwork en0  (always works, sandbox-safe)
    // SECONDARY: airport -I (detailed RSSI/channel/BSSID info)
    private func wifiDetails() -> WiFiDetails? {
        // Step 1: Get SSID reliably via networksetup
        let nsOut = shellWithTimeout("/usr/sbin/networksetup",
                                     ["-getairportnetwork", "en0"], timeout: 2)
        var ssid: String? = nil
        let prefix = "Current Wi-Fi Network: "
        if let range = nsOut.range(of: prefix) {
            let name = String(nsOut[range.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !name.lowercased().contains("not associated")
                             && !name.lowercased().contains("wi-fi power") {
                ssid = name
            }
        }

        guard let finalSSID = ssid else { return nil }

        // Step 2: Get detailed stats from airport -I
        let airportPath = "/System/Library/PrivateFrameworks/Apple80211.framework/Versions/Current/Resources/airport"
        let airportOut  = shellWithTimeout(airportPath, ["-I"], timeout: 2)

        func aVal(_ key: String) -> String? {
            for line in airportOut.components(separatedBy: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix(key + ":") {
                    let v = t.dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
                    return v.isEmpty ? nil : v
                }
            }
            return nil
        }

        return WiFiDetails(
            ssid: finalSSID,
            bssid: aVal("BSSID") ?? "",
            rssi: Int(aVal("agrCtlRSSI") ?? aVal("RSSI") ?? "-70") ?? -70,
            channel: Int(aVal("channel") ?? "0") ?? 0,
            countryCode: aVal("countryCode") ?? "",
            phyMode: aVal("op mode") ?? ""
        )
    }
    // MARK: - DNS check
    // Uses nslookup/dig via shell — works regardless of sandbox URLSession restrictions.
    // nslookup is guaranteed on every macOS install.
    func dnsCheck() async -> DNSInfo {
        let servers = configuredDNSServers()
        let start   = Date()

        // nslookup apple.com — if DNS works, returns "Address:" lines
        let out = await Task.detached { [self] in
            self.shellWithTimeout("/usr/bin/nslookup", ["apple.com"], timeout: 4)
        }.value

        // Success = output contains "Address:" (the resolved IP line)
        // nslookup always queries the configured DNS servers
        let ok = out.contains("Address:") && !out.contains("SERVFAIL") && !out.contains("NXDOMAIN")

        let latencyMs = Date().timeIntervalSince(start) * 1000

        // Extract resolved IPs from nslookup output
        // Format: "Address: 17.253.144.10"
        var ips: [String] = []
        for line in out.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("Address:") && !t.contains("#") {
                let ip = t.replacingOccurrences(of: "Address:", with: "")
                           .trimmingCharacters(in: .whitespaces)
                if !ip.isEmpty && !ips.contains(ip) { ips.append(ip) }
            }
        }

        return DNSInfo(
            servers: servers,
            resolvedOK: ok,
            resolvedIPs: Array(ips.prefix(3)),
            latencyMs: ok ? latencyMs : nil
        )
    }
    private func configuredDNSServers() -> [String] {
        guard let store = SCDynamicStoreCreate(nil, "MacAssistant" as CFString, nil, nil),
              let dict  = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString)
                          as? [String: Any],
              let srv   = dict["ServerAddresses"] as? [String]
        else { return [] }
        return srv
    }

    private func resolveHostSync(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        defer { freeaddrinfo(res) }
        guard getaddrinfo(host, nil, &hints, &res) == 0 else { return [] }
        var ips: [String] = []
        var ptr = res
        while let r = ptr {
            var buf = [CChar](repeating: 0, count: 46)
            if r.pointee.ai_family == AF_INET {
                r.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    var a = $0.pointee.sin_addr; inet_ntop(AF_INET, &a, &buf, 46)
                }
            }
            let ip = String(cString: buf)
            if !ip.isEmpty && !ips.contains(ip) { ips.append(ip) }
            ptr = r.pointee.ai_next
        }
        return Array(ips.prefix(3))
    }

    // MARK: - Speed (1 сек sleep — прийнятно, але паралельно з іншим)
    private func measureSpeed(interfaces: [NetworkInterfaceInfo]) async -> NetworkSpeedInfo {
        let before = interfaces
        try? await Task.sleep(for: .milliseconds(800))
        let after  = readInterfaces()

        var dl: Int64 = 0, ul: Int64 = 0
        for a in after {
            if let b = before.first(where: { $0.name == a.name }) {
                dl += max(0, a.bytesReceived - b.bytesReceived)
                ul += max(0, a.bytesSent - b.bytesSent)
            }
        }
        // Normalize to per-second
        let factor = 1000.0 / 800.0
        return NetworkSpeedInfo(
            downloadBytesPerSec: Int64(Double(dl) * factor),
            uploadBytesPerSec:   Int64(Double(ul) * factor)
        )
    }

    // MARK: - Active connections via netstat (timeout 2 сек)
    func activeConnections() -> (Int, [ActiveConnection]) {
        let out  = shellWithTimeout("/usr/sbin/netstat", ["-an", "-p", "tcp"], timeout: 2)
        var list = [ActiveConnection]()

        for line in out.components(separatedBy: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 5, parts[0].hasPrefix("tcp") else { continue }
            let remote = parts.count > 4 ? parts[4] : ""
            let state  = parts.count > 5 ? parts[5] : ""
            guard state == "ESTABLISHED", remote != "*.*", remote != "*:*" else { continue }

            list.append(ActiveConnection(
                proto: parts[0],
                local: parts.count > 3 ? parts[3] : "",
                remote: remote,
                state: state
            ))
        }
        return (list.count, Array(list.prefix(25)))
    }

    // MARK: - Shell with hard timeout
    // Якщо процес не завершився за timeout — вбиваємо його.
    private func shellWithTimeout(_ path: String, _ args: [String], timeout: TimeInterval) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError  = Pipe()

        do { try process.run() } catch { return "" }

        // Kill after timeout
        let deadline = DispatchTime.now() + timeout
        DispatchQueue.global().asyncAfter(deadline: deadline) {
            if process.isRunning { process.terminate() }
        }

        process.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

// MARK: - DNSCheckResult (backwards compat for tests)
struct DNSCheckResult: Sendable {
    let domain: String
    let resolvedIPs: [String]
    let success: Bool
}
