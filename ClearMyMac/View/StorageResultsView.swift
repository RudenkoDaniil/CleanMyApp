// StorageResultsView.swift
// ResultsView router для Storage категорії + всі sub-views.

import SwiftUI
import AppKit

// MARK: - StorageResultsView (router)

struct StorageResultsView: View {
    let data: ScanResultData

    var body: some View {
        switch data {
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
        default:
            EmptyView()
        }
    }
}

// MARK: - EmailAttachmentsResultView

struct EmailAttachmentsResultView: View {
    let attachments: [EmailAttachmentsUseCase.AttachmentItem]
    let totalSize: Int64
    let duplicatesSize: Int64
    @State private var showOnlyDuplicates = false

    private var displayed: [EmailAttachmentsUseCase.AttachmentItem] {
        showOnlyDuplicates
            ? attachments.filter { att in
                let downloadsPath = SmartFileScanner.realHomeDirectory()
                    .appendingPathComponent("Downloads").path
                return att.url.path.hasPrefix(downloadsPath) == false
              }
            : attachments
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    storageStat(icon: "paperclip", color: .indigo,
                        title: "Mail Attachments",
                        value: fmt(totalSize))
                    if duplicatesSize > 0 {
                        storageStat(icon: "doc.on.doc.fill", color: .orange,
                            title: "Also in Downloads",
                            value: fmt(duplicatesSize))
                    }
                    storageStat(icon: "number", color: .secondary,
                        title: "Files found",
                        value: "\(attachments.count)")
                }
                if duplicatesSize > 0 {
                    Toggle("Show only files also saved in Downloads", isOn: $showOnlyDuplicates)
                        .toggleStyle(.switch)
                        .font(.subheadline)
                }
                Text("Mail stores copies of all attachments. These are safe to delete — Mail can re-download them from the server.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)

            Divider()

            if attachments.isEmpty {
                storageEmptyView(icon: "paperclip", text: "No large Mail attachments found")
            } else {
                List(displayed) { item in
                    HStack(spacing: 10) {
                        fileTypeIcon(item.name)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Text(item.messageSubject.isEmpty ? "Mail attachment" : item.messageSubject)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(item.sizeFormatted)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.indigo)
                            Text(item.dateSaved.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.plain)
            }
        }
    }
}

// MARK: - BrowserCacheResultView

struct BrowserCacheResultView: View {
    let items: [BrowserCacheUseCase.BrowserCacheItem]
    let totalSize: Int64
    let byBrowser: [String: Int64]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Spacer()
                    VStack(spacing: 4) {
                        Text(fmt(totalSize))
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .foregroundStyle(.indigo)
                        Text("Total browser cache")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("Safe to delete — browsers rebuild cache automatically")
                            .font(.caption).foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
                .padding(.top, 16)

                if !byBrowser.isEmpty {
                    storageSection(title: "BY BROWSER") {
                        ForEach(Array(byBrowser.sorted { $0.value > $1.value }.enumerated()),
                                id: \.element.key) { idx, entry in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack(spacing: 12) {
                                Image(systemName: browserIcon(entry.key))
                                    .foregroundStyle(.indigo).frame(width: 24)
                                Text(entry.key).font(.system(size: 13))
                                Spacer()
                                GeometryReader { geo in
                                    let maxSize = byBrowser.values.max() ?? 1
                                    let fraction = CGFloat(entry.value) / CGFloat(maxSize)
                                    ZStack(alignment: .leading) {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(Color.indigo.opacity(0.15))
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(Color.indigo)
                                            .frame(width: geo.size.width * fraction)
                                    }
                                }
                                .frame(width: 80, height: 6)
                                Text(fmt(entry.value))
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.indigo)
                                    .frame(width: 72, alignment: .trailing)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                storageSection(title: "CACHE BREAKDOWN") {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { Divider().padding(.leading, 16) }
                        HStack(spacing: 12) {
                            Image(systemName: browserIcon(item.browser))
                                .foregroundStyle(.secondary).frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.browser).font(.system(size: 13, weight: .medium))
                                Text(item.cacheType.rawValue)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.sizeFormatted)
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.indigo)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
                .padding(.horizontal, 16)

                Spacer(minLength: 20)
            }
        }
    }

    private func browserIcon(_ b: String) -> String {
        switch b.lowercased() {
        case "safari":  return "safari"
        case "chrome":  return "globe"
        case "firefox": return "flame"
        case "edge":    return "e.circle"
        case "brave":   return "shield"
        default:        return "globe"
        }
    }
}

// MARK: - IOSBackupsResultView

struct IOSBackupsResultView: View {
    let backups: [iOSBackupsUseCase.BackupItem]
    let totalSize: Int64
    let oldSize: Int64

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                storageStat(icon: "iphone", color: .indigo,
                    title: "Total backups", value: fmt(totalSize))
                if oldSize > 0 {
                    storageStat(icon: "clock.badge.exclamationmark", color: .orange,
                        title: "Old (90+ days)", value: fmt(oldSize))
                }
                storageStat(icon: "number", color: .secondary,
                    title: "Devices", value: "\(backups.count)")
            }
            .padding(16)

            Divider()

            if backups.isEmpty {
                storageEmptyView(icon: "iphone", text: "No iOS backups found\nBackups are stored in ~/Library/Application Support/MobileSync")
            } else {
                List(backups) { backup in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill((backup.isOld ? Color.orange : Color.indigo).opacity(0.12))
                                .frame(width: 38, height: 38)
                            Image(systemName: "iphone")
                                .foregroundStyle(backup.isOld ? .orange : .indigo)
                                .font(.system(size: 16))
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(backup.deviceName)
                                    .font(.system(size: 13, weight: .medium))
                                if backup.isOld {
                                    Text("OLD")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.orange.opacity(0.12))
                                        .clipShape(Capsule())
                                }
                                if backup.isEncrypted {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 9)).foregroundStyle(.green)
                                }
                            }
                            HStack(spacing: 8) {
                                if !backup.deviceModel.isEmpty {
                                    Text(backup.deviceModel)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if !backup.iOSVersion.isEmpty {
                                    Text("iOS \(backup.iOSVersion)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Text("Last backup: \(backup.lastBackupFormatted)")
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(backup.sizeFormatted)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(backup.isOld ? .orange : .indigo)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.plain)
            }
        }
    }
}

// MARK: - XcodeBloatResultView

struct XcodeBloatResultView: View {
    let items: [XcodeBloatUseCase.XcodeItem]
    let totalSize: Int64
    let safeSize: Int64

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                storageStat(icon: "hammer", color: .indigo,
                    title: "Total Xcode bloat", value: fmt(totalSize))
                storageStat(icon: "trash", color: .green,
                    title: "Safe to delete", value: fmt(safeSize))
                let unsafe = totalSize - safeSize
                if unsafe > 0 {
                    storageStat(icon: "exclamationmark.triangle", color: .orange,
                        title: "Review before delete", value: fmt(unsafe))
                }
            }
            .padding(16)

            Divider()

            if items.isEmpty {
                storageEmptyView(icon: "hammer", text: "No Xcode bloat found\nYour Xcode installation looks clean")
            } else {
                List(items) { item in
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8)
                                .fill((item.isSafeToDelete ? Color.green : Color.orange).opacity(0.12))
                                .frame(width: 38, height: 38)
                            Image(systemName: item.isSafeToDelete ? "trash.fill" : "folder.badge.questionmark")
                                .foregroundStyle(item.isSafeToDelete ? .green : .orange)
                                .font(.system(size: 14))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Text(item.kind.rawValue)
                                .font(.caption).foregroundStyle(.secondary)
                            Text(item.detail)
                                .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(item.sizeFormatted)
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.indigo)
                            Text(item.isSafeToDelete ? "Safe" : "Manual review")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(item.isSafeToDelete ? .green : .orange)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.plain)
            }
        }
    }
}

// MARK: - TimeMachineResultView

struct TimeMachineResultView: View {
    let output: TimeMachineUseCase.Output

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                // Status header
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(statusColor.opacity(0.15))
                            .frame(width: 52, height: 52)
                        Image(systemName: statusIcon)
                            .font(.system(size: 22))
                            .foregroundStyle(statusColor)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(output.isEnabled ? "Time Machine Active" : "Time Machine Disabled")
                            .font(.title3.weight(.semibold))
                        Text("Status: \(output.status)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 16)

                HStack(spacing: 10) {
                    tmStat("Last Backup", output.lastBackupFormatted,
                           icon: "clock", color: lastBackupColor)
                    tmStat("Destinations", "\(output.destinations.count)",
                           icon: "externaldrive", color: .indigo)
                    tmStat("Excluded", "\(output.excludedPaths.count) items",
                           icon: "xmark.circle", color: .secondary)
                }
                .padding(.horizontal, 16)

                if !output.destinations.isEmpty {
                    storageSection(title: "BACKUP DESTINATIONS") {
                        ForEach(Array(output.destinations.enumerated()), id: \.element.id) { idx, dest in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Image(systemName: "externaldrive.fill")
                                        .foregroundStyle(.indigo).frame(width: 20)
                                    Text(dest.name).font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    if dest.totalBytes > 0 {
                                        Text("\(Int(dest.usagePercent))% used")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                if dest.totalBytes > 0 {
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 3)
                                                .fill(Color.secondary.opacity(0.15))
                                            RoundedRectangle(cornerRadius: 3)
                                                .fill(dest.usagePercent > 90 ? Color.red : Color.indigo)
                                                .frame(width: geo.size.width * CGFloat(dest.usagePercent / 100))
                                        }
                                    }
                                    .frame(height: 6)
                                    HStack {
                                        Text(fmt(dest.usedBytes) + " used")
                                            .font(.caption2).foregroundStyle(.secondary)
                                        Spacer()
                                        Text(fmt(dest.freeBytes) + " free")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if !output.excludedPaths.isEmpty {
                    storageSection(title: "EXCLUDED FROM BACKUP") {
                        ForEach(Array(output.excludedPaths.prefix(10).enumerated()), id: \.offset) { idx, path in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary).font(.system(size: 11)).frame(width: 20)
                                Text(path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 6)
                        }
                    }
                    .padding(.horizontal, 16)
                }

                if let rec = recommendation {
                    HStack(spacing: 10) {
                        Image(systemName: rec.icon).foregroundStyle(rec.color)
                        Text(rec.text).font(.caption).foregroundStyle(rec.color.opacity(0.9))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(rec.color.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
                }

                Spacer(minLength: 20)
            }
        }
    }

    private var statusColor: Color {
        if !output.isEnabled { return .secondary }
        if output.status == "Backing Up" { return .blue }
        return .green
    }
    private var statusIcon: String {
        if !output.isEnabled { return "clock.arrow.circlepath" }
        if output.status == "Backing Up" { return "arrow.clockwise" }
        return "checkmark.circle.fill"
    }
    private var lastBackupColor: Color {
        guard let d = output.lastBackupDate else { return .red }
        let days = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
        return days > 7 ? .red : days > 2 ? .orange : .green
    }
    private var recommendation: (text: String, icon: String, color: Color)? {
        if !output.isEnabled {
            return ("Time Machine is disabled. Enable it to protect against data loss.",
                    "exclamationmark.triangle.fill", .orange)
        }
        guard let d = output.lastBackupDate else {
            return ("No backup has been made yet. Connect a drive and enable Time Machine.",
                    "exclamationmark.triangle.fill", .red)
        }
        let days = Calendar.current.dateComponents([.day], from: d, to: Date()).day ?? 0
        if days > 7 {
            return ("Last backup was \(days) days ago. Connect your backup drive soon.",
                    "exclamationmark.triangle.fill", .red)
        }
        return nil
    }
    private func tmStat(_ title: String, _ value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10)).foregroundStyle(color)
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).font(.system(size: 13, weight: .semibold)).foregroundStyle(color).lineLimit(1)
        }
        .padding(10)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Shared helpers

private func fmt(_ b: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}

private func storageStat(icon: String, color: Color, title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        Text(value)
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
    }
    .padding(10)
    .background(color.opacity(0.08))
    .clipShape(RoundedRectangle(cornerRadius: 8))
}

private func storageSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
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

private func storageEmptyView(icon: String, text: String) -> some View {
    VStack(spacing: 12) {
        Spacer()
        Image(systemName: icon).font(.system(size: 36)).foregroundStyle(.secondary)
        Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        Spacer()
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
}

private func fileTypeIcon(_ filename: String) -> some View {
    let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
    let (icon, color): (String, Color) = {
        switch ext {
        case "pdf":                              return ("doc.fill", .red)
        case "jpg", "jpeg", "png", "heic":       return ("photo.fill", .blue)
        case "mp4", "mov", "avi":                return ("film.fill", .purple)
        case "mp3", "m4a", "wav":                return ("music.note", .pink)
        case "zip", "rar", "7z":                 return ("doc.zipper", .orange)
        case "doc", "docx":                      return ("doc.richtext", .blue)
        case "xls", "xlsx":                      return ("tablecells", .green)
        default:                                 return ("doc.fill", .secondary)
        }
    }()
    return Image(systemName: icon).foregroundStyle(color).font(.system(size: 18)).frame(width: 28)
}
