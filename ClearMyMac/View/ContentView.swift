// ContentView.swift
import SwiftUI

// MARK: - ScanModule
enum ScanModule: String, CaseIterable, Identifiable {
    // Clean
    case junkFiles    = "Junk Files"
    case largeFiles   = "Large Files"
    case duplicates   = "Duplicates"
    // Apps
    case appManager   = "App Manager"
    case startupItems = "Startup Items"
    // System
    case memory       = "Memory"
    case diskHealth   = "Disk Health"
    case battery      = "Battery"
    // Storage
    case emailAttachments = "Email Attachments"
    case browserCache     = "Browser Cache"
    case iosBackups       = "iOS Backups"
    case xcodeloat        = "Xcode Bloat"
    case timeMachine      = "Time Machine"
    // Security
    case privacy      = "Privacy Audit"
    case security     = "Security Check"
    // Network
    case network      = "Network"
    // AI
    case assistant    = "AI Assistant"
    // Diagnostics
    case bootTime        = "Boot Time"
    case energy          = "Energy & Power"
    case suspiciousProcs = "Suspicious Processes"
    case loginItemsAudit = "Login Items Audit"
    case openPorts       = "Open Ports"
    case diskIO          = "Disk I/O"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .junkFiles:          return "trash"
        case .largeFiles:         return "doc.zipper"
        case .duplicates:         return "doc.on.doc"
        case .appManager:         return "square.grid.2x2"
        case .startupItems:       return "play.circle"
        case .memory:             return "memorychip"
        case .diskHealth:         return "internaldrive"
        case .battery:            return "battery.75percent"
        case .emailAttachments:   return "paperclip"
        case .browserCache:       return "globe"
        case .iosBackups:         return "iphone"
        case .xcodeloat:          return "hammer"
        case .timeMachine:        return "clock.arrow.circlepath"
        case .privacy:            return "lock.shield"
        case .security:           return "checkmark.shield"
        case .network:            return "wifi"
        case .assistant:          return "brain"
        case .bootTime:           return "timer"
        case .energy:             return "bolt.fill"
        case .suspiciousProcs:    return "eye.trianglebadge.exclamationmark"
        case .loginItemsAudit:    return "list.bullet.rectangle.portrait"
        case .openPorts:          return "network.badge.shield.half.filled"
        case .diskIO:             return "internaldrive.fill"
        }
    }

    var color: Color {
        switch self {
        case .junkFiles, .largeFiles, .duplicates:
            return .orange
        case .appManager, .startupItems, .network:
            return .blue
        case .memory, .diskHealth:
            return .teal
        case .battery:
            return .green
        case .emailAttachments, .browserCache, .iosBackups, .xcodeloat, .timeMachine:
            return .indigo
        case .privacy, .security, .assistant:
            return .purple
        case .bootTime, .energy, .suspiciousProcs,
             .loginItemsAudit, .openPorts, .diskIO:
            return .cyan
        }
    }

    var category: ModuleCategory {
        switch self {
        case .junkFiles, .largeFiles, .duplicates:                              return .clean
        case .appManager, .startupItems:                                        return .apps
        case .memory, .diskHealth, .battery:                                    return .system
        case .emailAttachments, .browserCache, .iosBackups, .xcodeloat,
             .timeMachine:                                                       return .storage
        case .privacy, .security:                                               return .security
        case .network:                                                          return .network
        case .assistant:                                                        return .ai
        case .bootTime, .energy, .suspiciousProcs,
             .loginItemsAudit, .openPorts, .diskIO:                             return .diagnostics
        }
    }

    var description: String {
        switch self {
        case .junkFiles:          return "Caches, logs, temp files, saved states"
        case .largeFiles:         return "Files above 50 MB anywhere on disk"
        case .duplicates:         return "Identical files found via SHA-256"
        case .appManager:         return "Installed apps and orphaned leftovers"
        case .startupItems:       return "Login items, LaunchAgents, Daemons"
        case .memory:             return "RAM usage, pressure, wired memory"
        case .diskHealth:         return "Volumes, free space, S.M.A.R.T. status"
        case .battery:            return "Health percentage, cycle count, temperature"
        case .emailAttachments:   return "Mail attachments duplicated from Downloads"
        case .browserCache:       return "Chrome, Safari, Firefox cache & data"
        case .iosBackups:         return "Old iPhone/iPad backups via Finder/iTunes"
        case .xcodeloat:          return "Simulator runtimes, device support, archives"
        case .timeMachine:        return "Backup size, last backup, excluded folders"
        case .privacy:            return "Camera, mic, contacts, TCC permissions"
        case .security:           return "FileVault, Gatekeeper, SIP, Firewall"
        case .network:            return "Connections, DNS check, traffic by process"
        case .assistant:          return "Local LLM via Ollama — no subscription"
        case .bootTime:           return "Boot duration and slow startup services"
        case .energy:             return "Battery drain apps and wake reasons"
        case .suspiciousProcs:    return "Unsigned processes and network listeners"
        case .loginItemsAudit:    return "Codesign check for all login items"
        case .openPorts:          return "Open ports and listening processes"
        case .diskIO:             return "Real-time disk read/write by process"
        }
    }

    var estimatedTime: String {
        switch self {
        case .junkFiles:          return "15–45 sec"
        case .largeFiles:         return "30–90 sec"
        case .duplicates:         return "1–3 min"
        case .appManager:         return "10–20 sec"
        case .startupItems:       return "2–5 sec"
        case .memory:             return "< 1 sec"
        case .diskHealth:         return "< 1 sec"
        case .battery:            return "< 1 sec"
        case .emailAttachments:   return "20–60 sec"
        case .browserCache:       return "5–15 sec"
        case .iosBackups:         return "5–10 sec"
        case .xcodeloat:          return "5–15 sec"
        case .timeMachine:        return "2–5 sec"
        case .privacy:            return "3–8 sec"
        case .security:           return "2–4 sec"
        case .network:            return "3–6 sec"
        case .assistant:          return "depends on model"
        case .bootTime:           return "5–15 sec"
        case .energy:             return "10–20 sec"
        case .suspiciousProcs:    return "15–30 sec"
        case .loginItemsAudit:    return "10–20 sec"
        case .openPorts:          return "3–8 sec"
        case .diskIO:             return "4 sec"
        }
    }
}

// MARK: - ModuleCategory
enum ModuleCategory: String, CaseIterable {
    case clean    = "Clean"
    case apps     = "Apps"
    case system   = "System"
    case storage  = "Storage"
    case security = "Security"
    case network  = "Network"
    case ai          = "AI"
    case diagnostics = "Diagnostics"
}

// MARK: - ContentView
struct ContentView: View {
    @EnvironmentObject private var container: DIContainer
    @State private var selectedModule: ScanModule? = nil

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            SidebarView(selectedModule: $selectedModule)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 240)
        } detail: {
            if let module = selectedModule {
                ModuleDetailView(module: module)
                    .id(module.id)
            } else {
                OverviewView(selectedModule: $selectedModule)
            }
        }
    }
}
