// ModuleDetailView.swift
// Показується коли користувач вибирає модуль у sidebar.
// Містить: опис модуля, метадані, кнопку "Run Scan",
// прогрес-бар під час сканування, activity log.

import SwiftUI
import Combine

// MARK: - ModuleDetailView
struct ModuleDetailView: View {
    let module: ScanModule
    @EnvironmentObject private var container: DIContainer
    @StateObject private var vm: ModuleScanViewModel
    @State private var hasFullDiskAccess: Bool = true  // optimistic default

    init(module: ScanModule) {
        self.module = module
        self._vm = StateObject(wrappedValue: ModuleScanViewModel(module: module))
    }

    var body: some View {
        HSplitView {
            // Ліва частина: опис + кнопка + прогрес + лог
            leftPanel
                .frame(minWidth: 340)

            // Права частина: реальні результати
            ResultsView(vm: vm)
                .frame(minWidth: 300)
        }
        .navigationTitle(module.rawValue)
        .toolbar { toolbarItems }
        .onAppear {
            // Перевіряємо FDA при відкритті модуля
            hasFullDiskAccess = FullDiskAccessChecker.hasAccess
        }
    }

    // MARK: - Left panel
    private var leftPanel: some View {
        VStack(alignment: .leading, spacing: 0) {

            // FDA banner — показується якщо немає доступу
            if !hasFullDiskAccess {
                PermissionBannerView(hasAccess: $hasFullDiskAccess)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
            }

            // Header з іконкою і описом
            ModuleHeaderView(module: module)
                .padding(20)

            Divider()

            // Метадані — Category, Time, Status
            ModuleMetaView(module: module, vm: vm)
                .padding(20)

            Divider()

            // Кнопка + прогрес
            ScanControlView(vm: vm)
                .padding(20)

            Divider()

            // Activity Log
            ActivityLogView(log: vm.activityLog)

            Spacer(minLength: 0)
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    // MARK: - Toolbar
    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                vm.startScan()
            } label: {
                Label("Run Scan", systemImage: "play.fill")
            }
            .disabled(vm.phase == .scanning)
            .keyboardShortcut("r", modifiers: .command)
        }

        if vm.phase == .scanning {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    vm.cancelScan()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
            }
        }
    }
}

// MARK: - ModuleHeaderView
struct ModuleHeaderView: View {
    let module: ScanModule

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            // Велика іконка
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(module.color.opacity(0.15))
                    .frame(width: 52, height: 52)
                Image(systemName: module.icon)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(module.color)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(module.rawValue)
                    .font(.title3)
                    .fontWeight(.semibold)

                Text(module.description)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Category badge
                Text(module.category.rawValue.uppercased())
                    .font(.system(size: 10, weight: .medium))
                    .tracking(0.6)
                    .foregroundStyle(module.color)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(module.color.opacity(0.12))
                    .clipShape(Capsule())
            }
        }
    }
}

// MARK: - ModuleMetaView
struct ModuleMetaView: View {
    let module: ScanModule
    @ObservedObject var vm: ModuleScanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .tracking(0.6)

            VStack(spacing: 0) {
                MetaRow(label: "Category",  value: module.category.rawValue)
                Divider().padding(.leading, 100)
                MetaRow(label: "Est. time", value: module.estimatedTime)
                Divider().padding(.leading, 100)
                MetaRow(label: "Status",    value: vm.phase.rawValue,
                        valueColor: phaseColor(vm.phase))
                if vm.phase == .scanning {
                    Divider().padding(.leading, 100)
                    MetaRow(label: "Progress",
                            value: String(format: "%.0f%%", vm.progress * 100))
                }
            }
            .background(Color(NSColor.windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(NSColor.separatorColor), lineWidth: 0.5)
            )
        }
    }

    private func phaseColor(_ phase: ScanPhase) -> Color? {
        switch phase {
        case .scanning, .processing: return .orange
        case .completed:             return .green
        case .failed:                return .red
        case .cancelled:             return .secondary
        default:                     return nil
        }
    }
}

struct MetaRow: View {
    let label: String
    let value: String
    var valueColor: Color? = nil

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)

            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(valueColor ?? .primary)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: - ScanControlView
struct ScanControlView: View {
    @ObservedObject var vm: ModuleScanViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {

            // Прогрес-бар — показується тільки під час сканування
            if vm.phase == .scanning {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(vm.currentActivity)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(String(format: "%.0f%%", vm.progress * 100))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ProgressView(value: vm.progress)
                        .tint(vm.module.color)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Кнопки
            HStack(spacing: 8) {
                // Run / Running button
                Button {
                    vm.startScan()
                } label: {
                    HStack(spacing: 6) {
                        if vm.phase == .scanning {
                            SpinnerView(color: .white)
                                .frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11))
                        }
                        Text(vm.phase == .scanning ? "Running…" : vm.phase == .completed ? "Rescan" : "Run Scan")
                    }
                }
                .controlSize(.regular)
                .buttonStyle(.borderedProminent)
                .tint(vm.module.color)
                .disabled(vm.phase == .scanning)
                .keyboardShortcut("r", modifiers: .command)

                // Stop button
                if vm.phase == .scanning {
                    Button("Stop") {
                        vm.cancelScan()
                    }
                    .controlSize(.regular)
                    .transition(.opacity)
                }

                Spacer()

                // Результат після завершення
                if vm.phase == .completed {
                    Label("Scan complete", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                        .transition(.opacity)
                }
                if vm.phase == .failed {
                    Label("Failed", systemImage: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: vm.phase)
        }
    }
}

// MARK: - ActivityLogView
struct ActivityLogView: View {
    let log: [String]
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack {
                    Text("Activity Log")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .tracking(0.6)
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            .buttonStyle(.plain)

            Divider()

            if isExpanded {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(log.enumerated()), id: \.offset) { idx, line in
                                HStack(alignment: .top, spacing: 8) {
                                    // Префікс — остання строчка має курсор
                                    Text(idx == log.count - 1 ? "▶" : "·")
                                        .font(.system(size: 10, design: .monospaced))
                                        //.foregroundStyle(idx == log.count - 1 ? .orange : .tertiary)
                                        .frame(width: 12)

                                    Text(line)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(idx == log.count - 1 ? .primary : .secondary)
                                        .textSelection(.enabled)
                                }
                                .padding(.horizontal, 20)
                                .padding(.vertical, 1)
                                .id(idx)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .frame(maxHeight: 180)
                    .onChange(of: log.count) { _ in
                        withAnimation {
                            proxy.scrollTo(log.count - 1, anchor: .bottom)
                        }
                    }
                }
                .background(Color(NSColor.textBackgroundColor).opacity(0.5))
            }
        }
    }
}

// MARK: - ResultsPlaceholderView
// Права панель — поки empty state.
// У наступній ітерації тут будуть реальні результати.
struct ResultsPlaceholderView: View {
    let module: ScanModule
    let phase: ScanPhase

    var body: some View {
        VStack(spacing: 16) {
            Spacer()

            switch phase {
            case .idle:
                VStack(spacing: 10) {
                    Image(systemName: module.icon)
                        .font(.system(size: 40))
                        .foregroundStyle(module.color.opacity(0.4))
                    Text("Press Run Scan to start")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Text("Results will appear here")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                }

            case .scanning, .processing:
                VStack(spacing: 10) {
                    SpinnerView(color: module.color, size: 36)
                    Text("Scanning…")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

            case .completed:
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.green)
                    Text("Scan complete")
                        .font(.title3)
                    Text("Results panel coming next")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

            case .failed:
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.red)
                    Text("Scan failed")
                        .font(.title3)
                    Text("Check Activity Log for details")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

            case .cancelled:
                VStack(spacing: 10) {
                    Image(systemName: "stop.circle")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text("Scan cancelled")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color(NSColor.windowBackgroundColor))
    }
}
