// DiagnosticsUseCases.swift
// Use Cases для категорії Diagnostics.

import Foundation

// MARK: - BootTimeUseCase

final class BootTimeUseCase {

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> BootTimeOutput {
        onProgress(0.05, "Reading boot history...")

        async let boots  = readBootHistory()
        async let slow   = readSlowBootItems()
        async let kernel = readKernelBootTime()

        let (bootList, slowItems, kernelTime) = await (boots, slow, kernel)

        onProgress(1.0, "")

        let lastBoot   = bootList.first?.date ?? Date()
        let totalTime  = bootList.first?.duration ?? 0

        return BootTimeOutput(
            lastBootDate: lastBoot,
            totalBootTime: totalTime,
            kernelBootTime: kernelTime,
            slowItems: slowItems,
            recentBoots: bootList
        )
    }

    private func readBootHistory() async -> [BootEntry] {
        return await Task.detached {
            // `last reboot` — список перезавантажень
            let out = self.shell("/usr/bin/last", ["reboot"])
            var entries: [BootEntry] = []
            let lines = out.components(separatedBy: "\n")
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US")

            for line in lines.prefix(10) {
                guard line.contains("reboot") else { continue }
                // Парсимо дату з рядка "reboot    ~          Mon Jun  2 09:15"
                let parts = line.components(separatedBy: "  ").filter { !$0.isEmpty }
                guard parts.count >= 3 else { continue }

                // Витягуємо duration з pmset
                let duration = self.readBootDuration()
                let date = self.parseDateFromLastLine(line) ?? Date()

                entries.append(BootEntry(
                    date: date,
                    duration: duration,
                    kernelTime: duration * 0.3,
                    userSpaceTime: duration * 0.7
                ))
            }
            return entries
        }.value
    }

    private func readBootDuration() -> TimeInterval {
        // pmset -g log | grep "Wake from" або boot time через sysctl
        var boottime = timeval()
        var size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &boottime, &size, nil, 0)
        let bootDate = Date(timeIntervalSince1970: TimeInterval(boottime.tv_sec))
        // Різниця між boot і першим user login — приблизний boot time
        let loginOut = shell("/usr/bin/last", ["-1", NSUserName()])
        if let duration = parseLoginDuration(loginOut) {
            return duration
        }
        return 30.0 // fallback
    }

    private func readSlowBootItems() async -> [BootSlowItem] {
        return await Task.detached {
            // log show — читаємо boot messages
            let out = self.shell("/usr/bin/log", [
                "show", "--predicate",
                "subsystem == 'com.apple.launchd' OR subsystem == 'com.apple.xpc'",
                "--style", "syslog", "--last", "boot", "--info"
            ])
            var items: [BootSlowItem] = []

            // Шукаємо рядки з часом виконання
            for line in out.components(separatedBy: "\n") {
                if line.contains("elapsed") || line.contains("timeout") || line.contains("slow") {
                    let duration = self.extractDuration(from: line)
                    let name = self.extractServiceName(from: line)
                    if duration > 0.5 && !name.isEmpty {
                        items.append(BootSlowItem(
                            name: name, duration: duration,
                            category: self.categorize(name)
                        ))
                    }
                }
            }

            // Також читаємо LaunchAgents з довгим часом старту
            let launchOut = self.shell("/bin/launchctl", ["list"])
            for line in launchOut.components(separatedBy: "\n") {
                let parts = line.components(separatedBy: "\t")
                guard parts.count >= 3 else { continue }
                let label = parts[2].trimmingCharacters(in: .whitespaces)
                if label.isEmpty || label == "Label" { continue }
                // Якщо статус не 0 — можливо є затримка
                if let status = Int(parts[1].trimmingCharacters(in: .whitespaces)), status != 0 {
                    items.append(BootSlowItem(
                        name: label,
                        duration: 0,
                        category: "launchd"
                    ))
                }
            }

            return Array(items.sorted { $0.duration > $1.duration }.prefix(20))
        }.value
    }

    private func readKernelBootTime() async -> TimeInterval {
        return await Task.detached {
            let out = self.shell("/usr/bin/log", [
                "show", "--predicate", "eventMessage CONTAINS 'Kernel cache'",
                "--style", "syslog", "--last", "boot"
            ])
            return self.extractDuration(from: out)
        }.value
    }

    // MARK: Helpers
    private func shell(_ path: String, _ args: [String]) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if p.isRunning { p.terminate() } }
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    private func parseDateFromLastLine(_ line: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "EEE MMM d HH:mm"
        // Витягуємо дату з кінця рядка
        let pattern = #"(\w{3}\s+\w{3}\s+\d+\s+\d+:\d+)"#
        if let range = line.range(of: pattern, options: .regularExpression) {
            return formatter.date(from: String(line[range]))
        }
        return nil
    }

    private func parseLoginDuration(_ out: String) -> TimeInterval? {
        // "still logged in" або "(01:23)" формат
        let pattern = #"\((\d+):(\d+)\)"#
        guard let range = out.range(of: pattern, options: .regularExpression) else { return nil }
        let match = String(out[range]).replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        let parts = match.components(separatedBy: ":")
        guard parts.count == 2, let h = Double(parts[0]), let m = Double(parts[1]) else { return nil }
        return h * 3600 + m * 60
    }

    private func extractDuration(from line: String) -> TimeInterval {
        let pattern = #"(\d+\.?\d*)\s*(ms|sec|s)\b"#
        guard let range = line.range(of: pattern, options: .regularExpression) else { return 0 }
        let match = String(line[range])
        let numStr = match.components(separatedBy: CharacterSet.letters.union(.whitespaces)).joined()
        let val = Double(numStr.trimmingCharacters(in: .whitespaces)) ?? 0
        return match.contains("ms") ? val / 1000.0 : val
    }

    private func extractServiceName(from line: String) -> String {
        // com.apple.something або com.company.app
        let pattern = #"com\.[a-zA-Z0-9._-]+"#
        if let range = line.range(of: pattern, options: .regularExpression) {
            return String(line[range])
        }
        return ""
    }

    private func categorize(_ name: String) -> String {
        if name.contains("kernel") { return "kernel" }
        if name.contains("launchd") || name.hasPrefix("com.apple.") { return "system" }
        return "app"
    }
}

// MARK: - EnergyUseCase

final class EnergyUseCase {

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> EnergyOutput {
        onProgress(0.1, "Reading energy impact...")

        async let apps  = readEnergyApps()
        async let wakes = readWakeReasons()

        let (energyApps, wakeList) = await (apps, wakes)
        onProgress(1.0, "")

        let avgWakes = wakeList.count > 0
            ? Double(wakeList.count) / 7.0
            : 0

        let recs = buildRecommendations(apps: energyApps, wakes: wakeList)

        return EnergyOutput(
            topEnergyApps: energyApps,
            wakeReasons: wakeList,
            avgWakesPerNight: avgWakes,
            totalWakesLastWeek: wakeList.count,
            batterySaverRecommendations: recs
        )
    }

    private func readEnergyApps() async -> [EnergyAppItem] {
        return await Task.detached {
            // pmset -g log | grep -i "useractivity\|appwake\|process"
            let out = self.shell("/usr/bin/pmset", ["-g", "log"])
            var appImpact: [String: (energy: Double, wakes: Int, cpu: Double)] = [:]

            for line in out.components(separatedBy: "\n") {
                // Шукаємо рядки з іменами додатків і їх impact
                if line.contains("useractivity") || line.contains("appwake") {
                    let parts = line.components(separatedBy: " ").filter { !$0.isEmpty }
                    for part in parts {
                        if part.contains(".app") || (part.contains(".") && part.count > 5 && !part.contains("/")) {
                            let name = URL(fileURLWithPath: part).lastPathComponent
                            appImpact[name, default: (0, 0, 0)].wakes += 1
                        }
                    }
                }
            }

            // top -l 2 -s 1 -stats pid,command,power — реальний energy impact
            let topOut = self.shell("/usr/bin/top", ["-l", "2", "-s", "1", "-stats", "pid,command,power", "-n", "15"])
            var seenSecondSample = false
            for line in topOut.components(separatedBy: "\n") {
                if line.contains("PID") { seenSecondSample = true; continue }
                guard seenSecondSample else { continue }
                let parts = line.components(separatedBy: " ").filter { !$0.isEmpty }
                guard parts.count >= 3 else { continue }
                let name   = parts[1]
                let impact = Double(parts.last ?? "0") ?? 0
                guard impact > 0 else { continue }
                appImpact[name, default: (0, 0, 0)].energy += impact
            }

            return appImpact
                .map { name, vals in
                    EnergyAppItem(
                        name: name, bundleID: "",
                        avgEnergyImpact: vals.energy,
                        wakeCount: vals.wakes,
                        cpuTime: vals.cpu
                    )
                }
                .filter { $0.avgEnergyImpact > 0 || $0.wakeCount > 0 }
                .sorted { $0.avgEnergyImpact > $1.avgEnergyImpact }
                .prefix(15)
                .map { $0 }
        }.value
    }

    private func readWakeReasons() async -> [WakeReason] {
        return await Task.detached {
            let out = self.shell("/usr/bin/pmset", ["-g", "log"])
            var wakes: [WakeReason] = []
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

            for line in out.components(separatedBy: "\n") {
                guard line.contains("Wake reason") || line.contains("DarkWake") ||
                      line.contains("Wake from") else { continue }

                let reason = self.extractWakeReason(from: line)
                let source = self.classifyWakeSource(line)
                let date   = self.extractDate(from: line, formatter: formatter) ?? Date()

                wakes.append(WakeReason(date: date, reason: reason, source: source))
            }
            return Array(wakes.suffix(50).reversed())
        }.value
    }

    private func buildRecommendations(apps: [EnergyAppItem], wakes: [WakeReason]) -> [String] {
        var recs: [String] = []
        if let top = apps.first, top.avgEnergyImpact > 50 {
            recs.append("\(top.name) has very high energy impact — consider quitting when not in use")
        }
        let btWakes = wakes.filter { $0.source == "bluetooth" }.count
        if btWakes > 5 { recs.append("Bluetooth is waking your Mac frequently (\(btWakes)x) — disable Bluetooth when sleeping") }
        let netWakes = wakes.filter { $0.source == "network" }.count
        if netWakes > 10 { recs.append("Network activity is waking your Mac (\(netWakes)x) — check network settings") }
        return recs
    }

    private func extractWakeReason(from line: String) -> String {
        if let range = line.range(of: "Wake reason: ") {
            let rest = line[range.upperBound...]
            return String(rest.prefix(60))
        }
        if let range = line.range(of: "DarkWake") {
            let rest = line[range.lowerBound...]
            return String(rest.prefix(80))
        }
        return String(line.prefix(80))
    }

    private func classifyWakeSource(_ line: String) -> String {
        let l = line.lowercased()
        if l.contains("bluetooth") || l.contains("bt")  { return "bluetooth" }
        if l.contains("network") || l.contains("tcpip") { return "network" }
        if l.contains("rtc") || l.contains("alarm")     { return "rtc" }
        if l.contains("user") || l.contains("hid")      { return "user" }
        return "unknown"
    }

    private func extractDate(from line: String, formatter: DateFormatter) -> Date? {
        let pattern = #"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}"#
        guard let range = line.range(of: pattern, options: .regularExpression) else { return nil }
        return formatter.date(from: String(line[range]))
    }

    private func shell(_ path: String, _ args: [String]) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) { if p.isRunning { p.terminate() } }
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

// MARK: - SuspiciousProcessUseCase

final class SuspiciousProcessUseCase {

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> SuspiciousProcessOutput {
        onProgress(0.05, "Enumerating processes...")

        let allProcs = getProcessList()
        onProgress(0.3, "Checking signatures...")

        var suspicious: [SuspiciousProcess] = []
        let networkProcs = Set(getNetworkProcessPIDs())

        for (idx, proc) in allProcs.enumerated() {
            onProgress(0.3 + 0.6 * Double(idx) / Double(max(1, allProcs.count)),
                       "Checking \(proc.name)...")

            let (signed, signedBy) = checkSignature(path: proc.path)
            let ports = networkProcs.contains(proc.pid) ? getProcessPorts(pid: proc.pid) : []
            let reasons = buildSuspicionReasons(proc: proc, signed: signed, ports: ports)

            if !reasons.isEmpty || !signed {
                suspicious.append(SuspiciousProcess(
                    pid: proc.pid, name: proc.name, path: proc.path,
                    user: proc.user, memoryBytes: proc.memory, cpuPercent: proc.cpu,
                    isSigned: signed, signedBy: signedBy,
                    isListeningNetwork: !ports.isEmpty, openPorts: ports,
                    suspicionReasons: reasons
                ))
            }
        }

        onProgress(1.0, "")
        return SuspiciousProcessOutput(
            processes: suspicious.sorted { $0.riskLevel.rawValue < $1.riskLevel.rawValue },
            totalScanned: allProcs.count,
            unsignedCount: suspicious.filter { !$0.isSigned }.count,
            networkListeningCount: suspicious.filter { $0.isListeningNetwork }.count
        )
    }

    private struct ProcInfo { let pid: Int32; let name: String; let path: String; let user: String; let memory: Int64; let cpu: Double }

    private func getProcessList() -> [ProcInfo] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        sysctl(&mib, 4, nil, &size, nil, 0)
        let count = size / MemoryLayout<kinfo_proc>.size
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
        sysctl(&mib, 4, &procs, &size, nil, 0)

        return (0..<size/MemoryLayout<kinfo_proc>.size).compactMap { i in
            let p = procs[i]
            let pid = p.kp_proc.p_pid
            guard pid > 1 else { return nil }
            let name = withUnsafeBytes(of: p.kp_proc.p_comm) { ptr in
                String(cString: ptr.bindMemory(to: CChar.self).baseAddress!)
            }
            guard !name.isEmpty else { return nil }

            var taskInfo = proc_taskinfo()
            let ret = proc_pidinfo(pid, 4, 0, &taskInfo, Int32(MemoryLayout<proc_taskinfo>.size))

            // Шлях до виконуваного файлу
            var pathBuf = [CChar](repeating: 0, count: 4096)
            proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let path = String(cString: pathBuf)

            return ProcInfo(
                pid: pid, name: name, path: path,
                user: "", memory: ret > 0 ? Int64(taskInfo.pti_resident_size) : 0,
                cpu: 0
            )
        }
    }

    private func checkSignature(path: String) -> (Bool, String?) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return (false, nil) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-dv", "--verbose=2", path]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        guard (try? p.run()) != nil else { return (false, nil) }
        p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        if out.contains("Authority=Apple Root CA") { return (true, "Apple") }
        if let range = out.range(of: "Authority=") {
            let authority = String(out[range.upperBound...].prefix(60))
                .components(separatedBy: "\n").first ?? ""
            return (true, authority)
        }
        if p.terminationStatus == 0 { return (true, "Unknown") }
        return (false, nil)
    }

    private func getNetworkProcessPIDs() -> [Int32] {
        let out = shell("/usr/sbin/lsof", ["-iTCP", "-iUDP", "-n", "-P", "-F", "p"])
        return out.components(separatedBy: "\n")
            .filter { $0.hasPrefix("p") }
            .compactMap { Int32($0.dropFirst()) }
    }

    private func getProcessPorts(pid: Int32) -> [Int] {
        let out = shell("/usr/sbin/lsof", ["-i", "-n", "-P", "-a", "-p", "\(pid)", "-F", "n"])
        return out.components(separatedBy: "\n")
            .filter { $0.hasPrefix("n") }
            .compactMap { line -> Int? in
                let s = String(line.dropFirst())
                if let col = s.lastIndex(of: ":") {
                    return Int(s[s.index(after: col)...])
                }
                return nil
            }
    }

    private func buildSuspicionReasons(proc: ProcInfo, signed: Bool, ports: [Int]) -> [String] {
        var reasons: [String] = []
        if !signed && !proc.path.hasPrefix("/System") && !proc.path.hasPrefix("/usr") {
            reasons.append("Unsigned executable")
        }
        if !ports.isEmpty {
            reasons.append("Listening on network port(s): \(ports.prefix(3).map { String($0) }.joined(separator: ", "))")
        }
        let suspiciousNames = ["miner", "hack", "spy", "keylog", "inject", "backdoor"]
        if suspiciousNames.contains(where: { proc.name.lowercased().contains($0) }) {
            reasons.append("Suspicious process name pattern")
        }
        if proc.path.contains("/tmp/") || proc.path.contains("/var/folders/") {
            reasons.append("Running from temp directory")
        }
        return reasons
    }

    private func shell(_ path: String, _ args: [String]) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { if p.isRunning { p.terminate() } }
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

// MARK: - LoginItemsAuditUseCase

final class LoginItemsAuditUseCase {

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> [LoginItemAudit] {
        onProgress(0.1, "Reading login items...")
        let items = readLoginItems()
        onProgress(0.4, "Checking signatures...")

        var audits: [LoginItemAudit] = []
        for (idx, item) in items.enumerated() {
            onProgress(0.4 + 0.55 * Double(idx) / Double(max(1, items.count)),
                       "Auditing \(item.name)...")
            let audit = auditItem(item)
            audits.append(audit)
        }

        onProgress(1.0, "")
        return audits.sorted { $0.riskLevel.rawValue < $1.riskLevel.rawValue }
    }

    private struct RawItem { let name: String; let path: String; let bundleID: String?; let enabled: Bool }

    private func readLoginItems() -> [RawItem] {
        var items: [RawItem] = []
        let home = NSHomeDirectory()

        // LaunchAgents
        let agentPaths = [
            "\(home)/Library/LaunchAgents",
            "/Library/LaunchAgents",
            "/Library/LaunchDaemons"
        ]
        for dir in agentPaths {
            guard let contents = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for file in contents where file.hasSuffix(".plist") {
                let path = "\(dir)/\(file)"
                if let plist = NSDictionary(contentsOfFile: path),
                   let program = (plist["ProgramArguments"] as? [String])?.first
                                 ?? plist["Program"] as? String {
                    let label = plist["Label"] as? String ?? file
                    let enabled = !(plist["Disabled"] as? Bool ?? false)
                    items.append(RawItem(name: label, path: program, bundleID: nil, enabled: enabled))
                }
            }
        }
        return items
    }

    private func auditItem(_ item: RawItem) -> LoginItemAudit {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-dv", "--verbose=2", item.path]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        _ = try? p.run(); p.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        let signed = p.terminationStatus == 0
        var signedBy: String? = nil
        var valid = signed

        if let range = out.range(of: "Authority=") {
            signedBy = String(out[range.upperBound...].prefix(60))
                .components(separatedBy: "\n").first
        }

        var reasons: [String] = []
        if !signed { reasons.append("Not code-signed") }
        if !item.enabled { reasons.append("Disabled") }
        if item.path.contains("/tmp/") { reasons.append("Located in temp folder") }
        if out.contains("CSSMERR") { reasons.append("Signature validation error"); valid = false }

        let risk: RiskLevel = !signed ? .high : (!valid ? .medium : .low)

        return LoginItemAudit(
            name: item.name, path: item.path,
            bundleID: item.bundleID, isEnabled: item.enabled,
            isSigned: signed, signedBy: signedBy, signatureValid: valid,
            codesignOutput: out, riskLevel: risk, riskReasons: reasons
        )
    }
}

// MARK: - OpenPortsUseCase

final class OpenPortsUseCase {

    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> OpenPortsOutput {
        onProgress(0.1, "Reading open ports...")
        let ports = await scanPorts()
        onProgress(1.0, "")

        let listening    = ports.filter { $0.state == "LISTEN" }
        let established  = ports.filter { $0.state == "ESTABLISHED" }
        let suspicious   = ports.filter { isSuspicious($0) }

        return OpenPortsOutput(
            ports: ports,
            listeningCount: listening.count,
            establishedCount: established.count,
            suspiciousPorts: suspicious
        )
    }

    private func scanPorts() async -> [OpenPort] {
        return await Task.detached {
            // lsof -iTCP -iUDP -n -P
            let out = self.shell("/usr/sbin/lsof", ["-iTCP", "-iUDP", "-n", "-P"])
            var ports: [OpenPort] = []
            var seen = Set<String>()

            for line in out.components(separatedBy: "\n").dropFirst() {
                let parts = line.components(separatedBy: " ").filter { !$0.isEmpty }
                guard parts.count >= 9 else { continue }

                let procName = parts[0]
                let pid      = Int32(parts[1]) ?? 0
                let proto    = parts[7].hasPrefix("TCP") ? "TCP" : "UDP"
                let addrStr  = parts[8]
                let state    = parts.count > 9 ? parts[9].trimmingCharacters(in: CharacterSet(charactersIn: "()")) : ""

                // Парсимо порт з "address:port"
                let portNum: Int
                if let col = addrStr.lastIndex(of: ":"),
                   let p = Int(addrStr[addrStr.index(after: col)...]) {
                    portNum = p
                } else { continue }

                let key = "\(pid)-\(portNum)-\(proto)-\(state)"
                guard !seen.contains(key) else { continue }
                seen.insert(key)

                ports.append(OpenPort(
                    port: portNum, proto: proto,
                    state: state.isEmpty ? "ESTABLISHED" : state,
                    processName: procName, pid: pid,
                    localAddress: addrStr, remoteAddress: nil
                ))
            }

            return ports.sorted { $0.port < $1.port }
        }.value
    }

    private func isSuspicious(_ port: OpenPort) -> Bool {
        let knownProcs = ["launchd", "configd", "discoveryd", "mDNSResponder",
                          "sharingd", "rapportd", "Dropbox", "Google", "Spotify"]
        if knownProcs.contains(where: { port.processName.contains($0) }) { return false }
        if port.port > 49000 { return false } // ephemeral ports
        if port.port < 1024 && !["ssh", "http", "https"].contains(port.serviceDescription.lowercased()) {
            return true
        }
        return false
    }

    private func shell(_ path: String, _ args: [String]) -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = Pipe()
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { if p.isRunning { p.terminate() } }
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

// MARK: - DiskIOUseCase

final class DiskIOUseCase {

    // Два заміри з дельтою — як CPU usage
    func execute(onProgress: @escaping (Double, String) -> Void) async throws -> DiskIOOutput {
        onProgress(0.2, "Taking first I/O sample...")
        let sample1 = await sampleDiskIO()

        onProgress(0.5, "Waiting for second sample...")
        try await Task.sleep(for: .seconds(2))

        onProgress(0.8, "Taking second I/O sample...")
        let sample2 = await sampleDiskIO()

        onProgress(1.0, "")
        return buildOutput(from: sample1, to: sample2)
    }

    private struct IOSample {
        let pid: Int32
        let name: String
        let bytesRead: Int64
        let bytesWritten: Int64
    }

    private func sampleDiskIO() async -> [IOSample] {
        return await Task.detached {
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
            var size = 0
            sysctl(&mib, 4, nil, &size, nil, 0)
            let count = size / MemoryLayout<kinfo_proc>.size
            var procs = [kinfo_proc](repeating: kinfo_proc(), count: count)
            sysctl(&mib, 4, &procs, &size, nil, 0)

            var samples: [IOSample] = []
            for i in 0..<size/MemoryLayout<kinfo_proc>.size {
                let pid = procs[i].kp_proc.p_pid
                guard pid > 1 else { continue }
                let name = withUnsafeBytes(of: procs[i].kp_proc.p_comm) { ptr in
                    String(cString: ptr.bindMemory(to: CChar.self).baseAddress!)
                }

                // Read disk I/O via proc_pidinfo PROC_PIDTASKINFO (flavor 4)
                // pti_diskio_bytesread/written exist in proc_taskinfo but
                // are not bridged to Swift — use shell iotop-style via sysctl instead.
                // Fallback: use kp_eproc.e_stats which has rusage
                let bytesRead:    Int64
                let bytesWritten: Int64
                if let ru = procs[i].kp_proc.p_ru {
                    bytesRead    = Int64(ru.pointee.ru_inblock) * 512
                    bytesWritten = Int64(ru.pointee.ru_oublock) * 512
                } else {
                    // p_ru not available for this process — skip
                    continue
                }
                guard bytesRead > 0 || bytesWritten > 0 else { continue }

                samples.append(IOSample(
                    pid: pid, name: name,
                    bytesRead: bytesRead,
                    bytesWritten: bytesWritten
                ))
            }
            return samples
        }.value
    }

    private func buildOutput(from s1: [IOSample], to s2: [IOSample]) -> DiskIOOutput {
        let map1 = Dictionary(s1.map { ($0.pid, $0) }, uniquingKeysWith: { $1 })
        var processes: [DiskIOProcess] = []

        for sample in s2 {
            guard let prev = map1[sample.pid] else { continue }
            let readDelta  = max(0, sample.bytesRead    - prev.bytesRead)
            let writeDelta = max(0, sample.bytesWritten - prev.bytesWritten)
            guard readDelta > 0 || writeDelta > 0 else { continue }

            processes.append(DiskIOProcess(
                pid: sample.pid, name: sample.name,
                readBytesPerSec:  readDelta / 2,
                writeBytesPerSec: writeDelta / 2,
                totalReadBytes:   sample.bytesRead,
                totalWriteBytes:  sample.bytesWritten
            ))
        }

        processes.sort { ($0.readBytesPerSec + $0.writeBytesPerSec) > ($1.readBytesPerSec + $1.writeBytesPerSec) }
        let topProcesses = Array(processes.prefix(15))
        let totalRead  = topProcesses.reduce(0) { $0 + $1.readBytesPerSec }
        let totalWrite = topProcesses.reduce(0) { $0 + $1.writeBytesPerSec }

        return DiskIOOutput(
            processes: topProcesses,
            totalReadPerSec: totalRead,
            totalWritePerSec: totalWrite
        )
    }
}
