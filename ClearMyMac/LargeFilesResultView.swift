// LargeFilesResultView.swift
// Відображає результати SmartFileScanner:
//   - Великі файли (з описами і категоріями)
//   - Developer data (з поясненням що можна чистити)
//   - Вміст кошика

import SwiftUI
import AppKit

// MARK: - LargeFilesResultView
struct LargeFilesResultView: View {
    let output: SmartScanOutput
    @State private var selectedTab: LargeTab = .large
    @State private var selectedDev: Set<UUID> = []
    @State private var isCleaning = false
    @State private var cleanMsg: String? = nil

    enum LargeTab: String, CaseIterable {
        case large  = "Large Files"
        case dev    = "Developer Data"
        case trash  = "Trash"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Smart File Scan").font(.headline)
                    Text("Total reclaimable: \(ByteCountFormatter.string(fromByteCount: output.totalReclaimable, countStyle: .file))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()

                // Stat badges
                HStack(spacing: 8) {
                    StatBadge(label: "Large", value: output.totalLargeSize, color: .blue)
                    StatBadge(label: "Dev", value: output.totalDeveloperSize, color: .orange)
                    StatBadge(label: "Trash", value: output.totalTrashSize, color: .red)
                }
            }
            .padding(16)

            // Tab bar
            Picker("", selection: $selectedTab) {
                ForEach(LargeTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            Divider()

            switch selectedTab {
            case .large:
                LargeFilesList(items: output.largeFiles)
            case .dev:
                DevDataList(
                    items: output.developerItems,
                    selected: $selectedDev,
                    isCleaning: $isCleaning,
                    cleanMsg: $cleanMsg
                )
            case .trash:
                SmallTrashList(items: output.trashItems, totalSize: output.totalTrashSize)
            }
        }
    }
}

// MARK: - StatBadge
struct StatBadge: View {
    let label: String
    let value: Int64
    let color: Color
    var body: some View {
        VStack(spacing: 1) {
            Text(ByteCountFormatter.string(fromByteCount: value, countStyle: .file))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(color.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - LargeFilesList
struct LargeFilesList: View {
    let items: [RichFileItem]
    @State private var filterKind: RichFileKind? = nil

    // Group by category
    private var categories: [FileCategory] {
        Array(Set(items.map { $0.category })).sorted { $0.rawValue < $1.rawValue }
    }

    private var filtered: [RichFileItem] {
        if let k = filterKind { return items.filter { $0.kind == k } }
        return items
    }

    var body: some View {
        VStack(spacing: 0) {
            if items.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 36)).foregroundStyle(.green.opacity(0.6))
                    Text("No files over 50 MB found").font(.title3).foregroundStyle(.secondary)
                    Text("Your home directory looks clean").font(.subheadline).foregroundStyle(.tertiary)
                }
                Spacer()
            } else {
                HStack {
                    Text("\(filtered.count) files")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    // Kind filter
                    Menu {
                        Button("All kinds") { filterKind = nil }
                        Divider()
                        ForEach(Array(Set(items.map { $0.kind })).sorted { $0.rawValue < $1.rawValue }, id: \.self) { kind in
                            Button(kind.rawValue) { filterKind = kind }
                        }
                    } label: {
                        Label(filterKind?.rawValue ?? "All", systemImage: "line.3.horizontal.decrease.circle")
                            .font(.caption)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)

                List(filtered) { item in
                    RichFileRow(item: item)
                        .contextMenu {
                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([item.url])
                            }
                            if item.isSafeToDelete {
                                Button("Move to Trash", role: .destructive) {
                                    try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                                }
                            }
                        }
                }
                .listStyle(.plain)
            }
        }
    }
}

// MARK: - RichFileRow
struct RichFileRow: View {
    let item: RichFileItem

    var body: some View {
        HStack(spacing: 10) {
            // Kind icon
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(kindColor(item.kind).opacity(0.12))
                    .frame(width: 28, height: 28)
                Image(systemName: item.kind.icon)
                    .font(.system(size: 13))
                    .foregroundStyle(kindColor(item.kind))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)

                    if item.isBundle {
                        Text("bundle")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.purple.opacity(0.1))
                            .clipShape(Capsule())
                    }
                    if item.isSafeToDelete {
                        Text("safe to clean")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.green.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
                Text(item.description)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(item.url.deletingLastPathComponent().path)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer()

            Text(item.sizeFormatted)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(item.size > 1_000_000_000 ? .red : item.size > 500_000_000 ? .orange : .secondary)
        }
        .padding(.vertical, 3)
    }

    private func kindColor(_ kind: RichFileKind) -> Color {
        switch kind {
        case .video, .photoLib:                  return .purple
        case .photo, .rawPhoto:                  return .teal
        case .audio:                             return .pink
        case .document:                          return .blue
        case .archive, .diskImage:               return .orange 
        case .virtualMachine:                    return .red
        case .trash:                             return .red
        default:                                 return .secondary
        }
    }
}

// MARK: - DevDataList
struct DevDataList: View {
    let items: [DeveloperDataItem]
    @Binding var selected: Set<UUID>
    @Binding var isCleaning: Bool
    @Binding var cleanMsg: String?

    private var safeItems: [DeveloperDataItem] { items.filter { $0.isSafeToDelete } }
    private var unsafeItems: [DeveloperDataItem] { items.filter { !$0.isSafeToDelete } }

    private var selectedSize: Int64 {
        items.filter { selected.contains($0.id) }.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Action bar
            HStack(spacing: 8) {
                Button("Select All Safe") {
                    selected = Set(safeItems.map { $0.id })
                }
                .buttonStyle(.bordered).controlSize(.small)

                if !selected.isEmpty {
                    Text("\(selected.count) selected · \(ByteCountFormatter.string(fromByteCount: selectedSize, countStyle: .file))")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        cleanSelected()
                    } label: {
                        Label(isCleaning ? "Cleaning…" : "Move to Trash", systemImage: "trash")
                    }
                    .buttonStyle(.borderedProminent).tint(.orange)
                    .controlSize(.small).disabled(isCleaning)
                } else {
                    Spacer()
                }

                if let msg = cleanMsg {
                    Text(msg).font(.caption).foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)

            Divider()

            List {
                if !safeItems.isEmpty {
                    Section("Safe to Clean (\(safeItems.count) items · \(ByteCountFormatter.string(fromByteCount: safeItems.reduce(0){$0+$1.size}, countStyle: .file)))") {
                        ForEach(safeItems) { item in
                            DevDataRow(item: item, isSelected: selected.contains(item.id)) {
                                if selected.contains(item.id) { selected.remove(item.id) }
                                else { selected.insert(item.id) }
                            }
                        }
                    }
                }

                if !unsafeItems.isEmpty {
                    Section("Review Before Deleting (\(unsafeItems.count) items)") {
                        ForEach(unsafeItems) { item in
                            DevDataRow(item: item, isSelected: false) { }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func cleanSelected() {
        let toClean = items.filter { selected.contains($0.id) }
        isCleaning = true
        Task {
            var freed: Int64 = 0
            var count = 0
            for item in toClean {
                if (try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)) != nil {
                    freed += item.size
                    count += 1
                }
            }
            await MainActor.run {
                cleanMsg = "✓ Moved \(count) items to Trash (\(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) freed)"
                selected = []
                isCleaning = false
            }
        }
    }
}

// MARK: - DevDataRow
struct DevDataRow: View {
    let item: DeveloperDataItem
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if item.isSafeToDelete {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isSelected ? .orange : .secondary)
                    .onTapGesture { onTap() }
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill((item.isSafeToDelete ? Color.orange : Color.secondary).opacity(0.1))
                    .frame(width: 28, height: 28)
                Image(systemName: item.kind.icon)
                    .font(.system(size: 13))
                    .foregroundStyle(item.isSafeToDelete ? .orange : .secondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.kind.rawValue)
                        .font(.system(size: 12, weight: .medium))
                    if !item.isSafeToDelete {
                        Text("review first")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.orange.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
                Text(item.explanation)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Text(item.sizeFormatted)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(item.size > 5_000_000_000 ? .red : item.size > 1_000_000_000 ? .orange : .secondary)
                .monospacedDigit()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture { if item.isSafeToDelete { onTap() } }
        .contextMenu {
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            }
        }
    }
}

// MARK: - SmallTrashList (used in LargeFiles > Trash tab)
struct SmallTrashList: View {
    let items: [RichFileItem]
    let totalSize: Int64
    @State private var emptying = false
    @State private var msg: String? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(items.count) items in Trash").font(.subheadline.weight(.medium))
                    Text(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file) + " will be freed")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    emptyTrash()
                } label: {
                    Label(emptying ? "Emptying…" : "Empty Trash", systemImage: "trash.fill")
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .controlSize(.small).disabled(emptying || items.isEmpty)
            }
            .padding(16)

            if let msg { Text(msg).font(.caption).foregroundStyle(.green).padding(.horizontal, 16) }

            Divider()

            if items.isEmpty {
                Spacer()
                Text("Trash is empty").foregroundStyle(.secondary)
                Spacer()
            } else {
                List(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.isBundle ? "folder.fill" : "doc.fill")
                            .foregroundStyle(.red).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Text("Deleted item").font(.caption).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(item.sizeFormatted).font(.system(size: 11)).monospacedDigit()
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func emptyTrash() {
        emptying = true
        Task.detached {
            // NSWorkspace.emptyTrash is macOS 15+ only
            // Use Finder via AppleScript for broader compatibility
            let script = NSAppleScript(source: "tell application \"Finder\" to empty trash")
            script?.executeAndReturnError(nil)
            await MainActor.run {
                self.msg = "✓ Trash emptied — \(ByteCountFormatter.string(fromByteCount: self.totalSize, countStyle: .file)) freed"
                self.emptying = false
            }
        }
    }
}

// MARK: - Updated JunkResultsView with Trash section
struct JunkResultsView: View {
    let items: [FileItem]
    let totalSize: Int64
    let trashItems: [RichFileItem]
    let trashSize: Int64
    @ObservedObject var vm: ModuleScanViewModel
    @State private var showTrash = true
    @State private var sortOrder: SortOrder = .sizeDesc
    @State private var emptyingTrash = false
    @State private var trashMsg: String? = nil

    enum SortOrder: String, CaseIterable {
        case sizeDesc = "Size ↓", sizeAsc = "Size ↑", nameAsc = "Name"
    }

    private var sorted: [FileItem] {
        switch sortOrder {
        case .sizeDesc: return items.sorted { $0.size > $1.size }
        case .sizeAsc:  return items.sorted { $0.size < $1.size }
        case .nameAsc:  return items.sorted { $0.name < $1.name }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(items.count) junk files").font(.headline)
                    Text(ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file) + " total")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Sort", selection: $sortOrder) {
                    ForEach(SortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).frame(width: 200)
            }
            .padding([.horizontal, .top], 16).padding(.bottom, 10)

            // Trash banner (якщо є що чистити)
            if !trashItems.isEmpty {
                TrashBanner(
                    trashItems: trashItems,
                    trashSize: trashSize,
                    isExpanded: $showTrash,
                    isEmptying: $emptyingTrash,
                    message: $trashMsg
                )
                .padding(.horizontal, 16).padding(.bottom, 8)
            }

            // Select / Clean bar
            HStack(spacing: 8) {
                Button(vm.selectedItems.count == items.count ? "Deselect All" : "Select All") {
                    if vm.selectedItems.count == items.count { vm.selectedItems = [] }
                    else { vm.selectedItems = Set(items.map { $0.id }) }
                }
                .buttonStyle(.bordered).controlSize(.small)

                if !vm.selectedItems.isEmpty {
                    let selSize = items.filter { vm.selectedItems.contains($0.id) }.reduce(0) { $0 + $1.size }
                    Text("\(vm.selectedItems.count) selected · \(ByteCountFormatter.string(fromByteCount: selSize, countStyle: .file))")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        vm.cleanSelected()
                    } label: {
                        Label(vm.isCleaning ? "Moving…" : "Move to Trash", systemImage: "trash")
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                    .controlSize(.small).disabled(vm.isCleaning)
                } else {
                    Spacer()
                }
                if let msg = vm.cleanMessage {
                    Text(msg).font(.caption).foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)

            Divider()

            List(sorted) { item in
                HStack(spacing: 10) {
                    Image(systemName: vm.selectedItems.contains(item.id) ? "checkmark.square.fill" : "square")
                        .foregroundStyle(vm.selectedItems.contains(item.id) ? .red : .secondary)
                        .onTapGesture {
                            if vm.selectedItems.contains(item.id) { vm.selectedItems.remove(item.id) }
                            else { vm.selectedItems.insert(item.id) }
                        }

                    Image(systemName: junkIcon(item.kind))
                        .foregroundStyle(junkColor(item.kind)).frame(width: 18)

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
                .contentShape(Rectangle())
                .onTapGesture {
                    if vm.selectedItems.contains(item.id) { vm.selectedItems.remove(item.id) }
                    else { vm.selectedItems.insert(item.id) }
                }
                .contextMenu {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([item.url])
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func junkIcon(_ k: FileKind) -> String {
        switch k {
        case .cache: return "square.stack.3d.down.right"
        case .log:   return "doc.text"
        case .temp:  return "clock.badge.xmark"
        default:     return "doc.fill"
        }
    }
    private func junkColor(_ k: FileKind) -> Color {
        switch k {
        case .cache: return .orange
        case .log:   return .blue
        case .temp:  return .gray
        default:     return .secondary
        }
    }
}

// MARK: - TrashBanner
struct TrashBanner: View {
    let trashItems: [RichFileItem]
    let trashSize: Int64
    @Binding var isExpanded: Bool
    @Binding var isEmptying: Bool
    @Binding var message: String?

    var body: some View {
        VStack(spacing: 0) {
            // Banner header
            HStack(spacing: 10) {
                Image(systemName: "trash.fill").foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Trash contains \(trashItems.count) items")
                        .font(.system(size: 12, weight: .medium))
                    Text(ByteCountFormatter.string(fromByteCount: trashSize, countStyle: .file) + " — empty to reclaim space")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    emptyTrash()
                } label: {
                    Label(isEmptying ? "Emptying…" : "Empty Trash", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .controlSize(.small).disabled(isEmptying)

                Button {
                    withAnimation { isExpanded.toggle() }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption)
                }
                .buttonStyle(.plain)
            }
            .padding(10)

            if let msg = message {
                Text(msg).font(.caption).foregroundStyle(.green).padding(.bottom, 6)
            }

            if isExpanded {
                Divider()
                VStack(spacing: 0) {
                    ForEach(trashItems.prefix(5)) { item in
                        HStack {
                            Image(systemName: item.isBundle ? "folder.fill" : "doc.fill")
                                .foregroundStyle(.red).frame(width: 16)
                            Text(item.name).font(.system(size: 11)).lineLimit(1)
                            Spacer()
                            Text(item.sizeFormatted).font(.system(size: 10)).monospacedDigit()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 4)
                    }
                    if trashItems.count > 5 {
                        Text("+ \(trashItems.count - 5) more items…")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(6)
                    }
                }
            }
        }
        .background(Color.red.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.2), lineWidth: 0.5))
    }

    private func emptyTrash() {
        isEmptying = true
        Task.detached {
            let script = NSAppleScript(source: "tell application \"Finder\" to empty trash")
            script?.executeAndReturnError(nil)
            await MainActor.run {
                self.message = "✓ Trash emptied — \(ByteCountFormatter.string(fromByteCount: self.trashSize, countStyle: .file)) freed"
                self.isEmptying = false
            }
        }
    }
}
