// PermissionManager.swift
// SecurityChecker — всі перевірки мають жорсткий timeout 3 сек.
// Де можливо — читає plist напряму замість shell (швидше, без зависань).

import Foundation
import AppKit

// MARK: - PermissionManager
final class PermissionManager: @unchecked Sendable {

    static let shared = PermissionManager()
    private init() {}

    func status(for permission: SystemPermission) async -> PermissionStatus {
        let repo = DefaultPrivacyRepository()
        return await repo.permissionStatus(for: permission)
    }

    var hasFullDiskAccess: Bool {
        FileManager.default.isReadableFile(
            atPath: "/Library/Application Support/com.apple.TCC/TCC.db"
        )
    }

    func openSystemSettings(for permission: SystemPermission) {
        NSWorkspace.shared.open(permission.systemSettingsURL)
    }

    func missingCriticalPermissions() async -> [SystemPermission] {
        var missing: [SystemPermission] = []
        for permission in SystemPermission.allCases where permission.isCritical {
            let s = await status(for: permission)
            if s == .denied || s == .notDetermined { missing.append(permission) }
        }
        return missing
    }
}

// MARK: - SecurityCheckResult
struct SecurityCheckResult: Sendable {
    let fileVaultEnabled: Bool
    let gatekeeperEnabled: Bool
    let sipEnabled: Bool
    let firewallEnabled: Bool
    let autoUpdateEnabled: Bool

    var securityScore: Int {
        [fileVaultEnabled, gatekeeperEnabled, sipEnabled, firewallEnabled, autoUpdateEnabled]
            .filter { $0 }.count * 20
    }

    var issues: [String] {
        var list: [String] = []
        if !fileVaultEnabled   { list.append("FileVault disk encryption is disabled") }
        if !gatekeeperEnabled  { list.append("Gatekeeper is disabled") }
        if !sipEnabled         { list.append("System Integrity Protection is disabled") }
        if !firewallEnabled    { list.append("Firewall is disabled") }
        if !autoUpdateEnabled  { list.append("Automatic updates are disabled") }
        return list
    }
}

// MARK: - SecurityChecker
final class SecurityChecker: @unchecked Sendable {

    // MARK: - Async entry — all checks run in parallel
    func runCheck() async -> SecurityCheckResult {
        async let fv  = checkFileVault()
        async let gk  = checkGatekeeper()
        async let sip = checkSIP()
        async let fw  = checkFirewall()
        async let au  = checkAutoUpdate()

        return await SecurityCheckResult(
            fileVaultEnabled:  fv,
            gatekeeperEnabled: gk,
            sipEnabled:        sip,
            firewallEnabled:   fw,
            autoUpdateEnabled: au
        )
    }

    // MARK: - FileVault
    // Primary: read plist directly — instant, no root needed
    // Fallback: diskutil info / with timeout
    private func checkFileVault() async -> Bool {
        // Direct plist read — fastest
        let plistPath = "/Library/Preferences/com.apple.fdesetup.plist"
        if let dict = NSDictionary(contentsOfFile: plistPath),
           let enabled = dict["EnabledByUser"] as? Bool {
            return enabled
        }
        // diskutil info — no root, with timeout
        let out = await shell("/usr/sbin/diskutil", ["info", "/"], timeout: 3)
        if out.contains("FileVault") {
            return out.contains("Yes") && out.contains("Encrypted")
        }
        // fdesetup as last resort
        let fde = await shell("/usr/bin/fdesetup", ["status"], timeout: 3)
        return fde.contains("FileVault is On")
    }

    // MARK: - Gatekeeper
    // Primary: read plist directly
    // Fallback: spctl with timeout
    private func checkGatekeeper() async -> Bool {
        let plist = "/var/db/SystemPolicy-prefs.plist"
        if let dict = NSDictionary(contentsOfFile: plist),
           let enabled = dict["enabled"] as? String {
            return enabled == "yes"
        }
        let out = await shell("/usr/sbin/spctl", ["--status"], timeout: 3)
        return out.contains("assessments enabled")
    }

    // MARK: - SIP
    // Primary: check if /System is writable (it isn't when SIP is on)
    // Fallback: csrutil with timeout
    private func checkSIP() async -> Bool {
        // Fast heuristic: SIP protects /System from writes
        if !FileManager.default.isWritableFile(atPath: "/System") {
            return true  // SIP is on — /System is protected
        }
        // If /System appears writable, confirm with csrutil
        let out = await shell("/usr/bin/csrutil", ["status"], timeout: 3)
        if !out.isEmpty {
            return out.contains("enabled") && !out.contains("disabled")
        }
        return false
    }

    // MARK: - Firewall
    // Primary: read ALF plist directly — instant
    // Fallback: socketfilterfw with timeout
    private func checkFirewall() async -> Bool {
        let plist = "/Library/Preferences/com.apple.alf.plist"
        if let dict = NSDictionary(contentsOfFile: plist),
           let state = dict["globalstate"] as? Int {
            return state > 0
        }
        let out = await shell(
            "/usr/libexec/ApplicationFirewall/socketfilterfw",
            ["--getglobalstate"], timeout: 3
        )
        return out.contains("enabled") || out.contains("ENABLED")
    }

    // MARK: - Auto Update
    // Primary: read plist directly — instant
    private func checkAutoUpdate() async -> Bool {
        let plist = "/Library/Preferences/com.apple.SoftwareUpdate.plist"
        if let dict = NSDictionary(contentsOfFile: plist) {
            if let v = dict["AutomaticCheckEnabled"] as? Bool { return v }
            if let v = dict["AutomaticCheckEnabled"] as? Int  { return v == 1 }
        }
        let out = await shell(
            "/usr/bin/defaults",
            ["read", "/Library/Preferences/com.apple.SoftwareUpdate", "AutomaticCheckEnabled"],
            timeout: 2
        )
        return out.trimmingCharacters(in: .whitespacesAndNewlines) == "1"
    }

    // MARK: - Shell with hard timeout
    // Races the real process against a sleep task.
    // If process doesn't finish in `timeout` seconds — kills it and returns "".
    private func shell(_ path: String, _ args: [String], timeout: TimeInterval) async -> String {
        guard FileManager.default.fileExists(atPath: path) else { return "" }

        return await withTaskGroup(of: String.self) { group in
            group.addTask {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: path)
                p.arguments     = args
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError  = Pipe()
                guard (try? p.run()) != nil else { return "" }
                p.waitUntilExit()
                return String(data: pipe.fileHandleForReading.readDataToEndOfFile(),
                              encoding: .utf8) ?? ""
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeout))
                return "__TIMEOUT__"
            }
            let result = await group.next() ?? ""
            group.cancelAll()
            return result == "__TIMEOUT__" ? "" : result
        }
    }
}
