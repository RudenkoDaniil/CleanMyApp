// PrivacyResultView.swift
// Показує які додатки мають доступ до кожного дозволу.
// Читає TCC.db напряму (потребує FDA) + NSWorkspace для іконок.

import SwiftUI
import AppKit

// MARK: - AppPermissionEntry (якщо ще не визначено)
struct AppPermissionEntry: Identifiable {
    let id = UUID()
    let bundleID: String
    let appName: String
    let permission: SystemPermission
    let allowed: Bool
    let appIcon: NSImage?
}

// MARK: - PrivacyViewModel

@MainActor
final class PrivacyViewModel: ObservableObject {
    @Published var appsByPermission: [SystemPermission: [AppPermissionEntry]] = [:]
    @Published var isLoading = false
    @Published var selectedPermission: SystemPermission? = nil

    func load(summaries: [PrivacySummaryItem], hasFDA: Bool) {
        guard hasFDA else { return }
        isLoading = true
        Task {
            var result: [SystemPermission: [AppPermissionEntry]] = [:]
            for perm in SystemPermission.allCases {
                result[perm] = await readApps(for: perm)
            }
            appsByPermission = result
            isLoading = false
        }
    }

    // Читаємо TCC.db — список додатків з дозволами
    private func readApps(for permission: SystemPermission) async -> [AppPermissionEntry] {
        let service = tccService(for: permission)
        guard let service else { return [] }

        // Шляхи TCC.db: user + system
        let dbPaths = [
            "\(NSHomeDirectory())/Library/Application Support/com.apple.TCC/TCC.db",
            "/Library/Application Support/com.apple.TCC/TCC.db"
        ]

        var entries: [AppPermissionEntry] = []
        for dbPath in dbPaths {
            guard FileManager.default.fileExists(atPath: dbPath) else { continue }
            let found = await queryTCC(dbPath: dbPath, service: service, permission: permission)
            entries.append(contentsOf: found)
        }

        // Дедуплікація за bundleID
        var seen = Set<String>()
        return entries.filter { seen.insert($0.bundleID).inserted }
    }

    private func queryTCC(dbPath: String, service: String, permission: SystemPermission) async -> [AppPermissionEntry] {
        return await Task.detached {
            // sqlite3 через shell — TCC.db захищений, але FDA дозволяє читати
            let output = await self.shell("/usr/bin/sqlite3", [
                dbPath,
                "SELECT client, auth_value FROM access WHERE service = '\(service)' ORDER BY client;"
            ])
            guard !output.isEmpty else { return [] }

            var result: [AppPermissionEntry] = []
            for line in output.components(separatedBy: "\n") {
                let parts = line.components(separatedBy: "|")
                guard parts.count >= 2 else { continue }
                let bundleID = parts[0].trimmingCharacters(in: .whitespaces)
                let authValue = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                guard !bundleID.isEmpty else { continue }

                // auth_value: 0=denied, 2=allowed, 3=limited
                let allowed = authValue == 2 || authValue == 3

                let appName = await self.appName(for: bundleID)
                let icon = await NSWorkspace.shared.icon(forFile: self.appPath(for: bundleID) ?? "")

                result.append(AppPermissionEntry(
                    bundleID: bundleID,
                    appName: appName,
                    permission: permission,
                    allowed: allowed,
                    appIcon: icon
                ))
            }
            return result.sorted { $0.allowed && !$1.allowed }
        }.value
    }

    private func appName(for bundleID: String) -> String {
        // Спочатку шукаємо через NSWorkspace
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        // Fallback: беремо останню частину bundleID
        return bundleID.components(separatedBy: ".").last ?? bundleID
    }

    private func appPath(for bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
    }

    private func tccService(for permission: SystemPermission) -> String? {
        switch permission {
        case .camera:           return "kTCCServiceCamera"
        case .microphone:       return "kTCCServiceMicrophone"
        case .contacts:         return "kTCCServiceAddressBook"
        case .calendar:         return "kTCCServiceCalendar"
        case .reminders:        return "kTCCServiceReminders"
        case .photos:           return "kTCCServicePhotos"
        case .location:         return "kTCCServiceLocation"
        case .accessibility:    return "kTCCServiceAccessibility"
        case .fullDiskAccess:   return "kTCCServiceSystemPolicyAllFiles"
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
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
            if p.isRunning { p.terminate() }
        }
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
}

// MARK: - PrivacyResultView

struct PrivacyResultView: View {
    let summaries: [PrivacySummaryItem]
    let hasFullDiskAccess: Bool

    @StateObject private var vm = PrivacyViewModel()
    @State private var selectedPermission: SystemPermission? = nil

    var body: some View {
        HStack(spacing: 0) {
            // ── Left: permission list
            permissionList
                .frame(width: 220)
                .background(Color(NSColor.windowBackgroundColor))

            Divider()

            // ── Right: apps for selected permission
            if let perm = selectedPermission {
                appsPanel(for: perm)
            } else {
                emptyState
            }
        }
        .onAppear {
            vm.load(summaries: summaries, hasFDA: hasFullDiskAccess)
            selectedPermission = summaries.first?.permission
        }
    }

    // MARK: - Permission List (ліва колонка)

    private var permissionList: some View {
        VStack(spacing: 0) {
            // FDA banner
            HStack(spacing: 8) {
                Image(systemName: hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .foregroundStyle(hasFullDiskAccess ? .green : .orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Full Disk Access")
                        .font(.system(size: 12, weight: .semibold))
                    Text(hasFullDiskAccess ? "Granted" : "Required to see apps")
                        .font(.caption)
                        .foregroundStyle(hasFullDiskAccess ? .green : .orange)
                }
                Spacer()
                if !hasFullDiskAccess {
                    Button {
                        NSWorkspace.shared.open(SystemPermission.fullDiskAccess.systemSettingsURL)
                    } label: {
                        Text("Fix")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
            .background(hasFullDiskAccess
                ? Color.green.opacity(0.06)
                : Color.orange.opacity(0.06))

            Divider()

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(summaries) { item in
                        permissionRow(item)
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 6)
            }
        }
    }

    private func permissionRow(_ item: PrivacySummaryItem) -> some View {
        let apps = vm.appsByPermission[item.permission] ?? []
        let allowedCount = apps.filter { $0.allowed }.count
        let isSelected = selectedPermission == item.permission

        return Button {
            selectedPermission = item.permission
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(permissionColor(item.permission).opacity(0.15))
                        .frame(width: 30, height: 30)
                    Image(systemName: permissionIcon(item.permission))
                        .font(.system(size: 14))
                        .foregroundStyle(permissionColor(item.permission))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.permission.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                    if vm.isLoading {
                        Text("Loading...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(allowedCount > 0
                            ? "\(allowedCount) app\(allowedCount == 1 ? "" : "s")"
                            : "No apps")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                // Status dot
                Circle()
                    .fill(statusColor(item.status))
                    .frame(width: 7, height: 7)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isSelected
                        ? permissionColor(item.permission).opacity(0.1)
                        : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Apps Panel (права колонка)

    private func appsPanel(for permission: SystemPermission) -> some View {
        let summary = summaries.first { $0.permission == permission }
        let apps = vm.appsByPermission[permission] ?? []
        let allowed = apps.filter { $0.allowed }
        let denied  = apps.filter { !$0.allowed }

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                // Header
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(permissionColor(permission).opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: permissionIcon(permission))
                            .font(.system(size: 20))
                            .foregroundStyle(permissionColor(permission))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(permission.displayName)
                            .font(.title3.weight(.semibold))
                        Text(permissionDescription(permission))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        NSWorkspace.shared.open(permission.systemSettingsURL)
                    } label: {
                        Label("Manage", systemImage: "gear")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)

                // Our app status
                if let s = summary {
                    HStack(spacing: 8) {
                        Image(systemName: statusIcon(s.status))
                            .foregroundStyle(statusColor(s.status))
                        Text("ClearMyMac: \(s.status.rawValue.capitalized)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(statusColor(s.status))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(statusColor(s.status).opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 16)
                }

                if vm.isLoading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                        .padding(.top, 30)
                } else if apps.isEmpty {
                    noAppsView(permission)
                } else {
                    // Allowed apps
                    if !allowed.isEmpty {
                        appSection(
                            title: "HAS ACCESS",
                            subtitle: "\(allowed.count) app\(allowed.count == 1 ? "" : "s")",
                            apps: allowed,
                            color: .green
                        )
                    }

                    // Denied apps
                    if !denied.isEmpty {
                        appSection(
                            title: "ACCESS DENIED",
                            subtitle: "\(denied.count) app\(denied.count == 1 ? "" : "s")",
                            apps: denied,
                            color: .red
                        )
                    }
                }

                Spacer(minLength: 20)
            }
        }
    }

    private func appSection(title: String, subtitle: String, apps: [AppPermissionEntry], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .tracking(0.7)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)

            VStack(spacing: 0) {
                ForEach(Array(apps.enumerated()), id: \.element.id) { idx, app in
                    if idx > 0 { Divider().padding(.leading, 52) }
                    appRow(app, color: color)
                }
            }
            .background(Color(NSColor.controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
            .padding(.horizontal, 16)
        }
    }

    private func appRow(_ app: AppPermissionEntry, color: Color) -> some View {
        HStack(spacing: 12) {
            // App icon
            if let icon = app.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: "app.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(app.appName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(app.bundleID)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            // Status badge
            Text(app.allowed ? "Allowed" : "Denied")
                .font(.caption.weight(.semibold))
                .foregroundStyle(app.allowed ? .green : .red)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background((app.allowed ? Color.green : Color.red).opacity(0.1))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func noAppsView(_ permission: SystemPermission) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text(hasFullDiskAccess
                ? "No apps have requested \(permission.displayName) access"
                : "Grant Full Disk Access to see which apps have this permission")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if !hasFullDiskAccess {
                Button("Open Privacy Settings") {
                    NSWorkspace.shared.open(SystemPermission.fullDiskAccess.systemSettingsURL)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "hand.raised")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("Select a permission to see which apps have access")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Helpers

    private func permissionIcon(_ p: SystemPermission) -> String {
        switch p {
        case .camera:           return "camera.fill"
        case .microphone:       return "mic.fill"
        case .contacts:         return "person.2.fill"
        case .calendar:         return "calendar"
        case .reminders:        return "checklist"
        case .photos:           return "photo.fill"
        case .location:         return "location.fill"
        case .accessibility:    return "accessibility"
        case .fullDiskAccess:   return "externaldrive.fill"
        }
    }

    private func permissionColor(_ p: SystemPermission) -> Color {
        switch p {
        case .camera:           return .red
        case .microphone:       return .orange
        case .contacts:         return .blue
        case .calendar:         return .teal
        case .reminders:        return .indigo
        case .photos:           return .purple
        case .location:         return .green
        case .accessibility:    return .cyan
        case .fullDiskAccess:   return .orange
        }
    }

    private func permissionDescription(_ p: SystemPermission) -> String {
        switch p {
        case .camera:           return "Apps that can access your camera"
        case .microphone:       return "Apps that can record audio"
        case .contacts:         return "Apps that can read your contacts"
        case .calendar:         return "Apps that can read or write calendar events"
        case .reminders:        return "Apps that can access your reminders"
        case .photos:           return "Apps that can access your photo library"
        case .location:         return "Apps that can see your location"
        case .accessibility:    return "Apps that can control your Mac"
        case .fullDiskAccess:   return "Apps with unrestricted file system access"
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
