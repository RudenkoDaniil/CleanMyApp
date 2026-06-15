// SidebarView.swift
// Ліва панель: список модулів згрупований по категоріях.
// Стандартний macOS sidebar з List + Section.

import SwiftUI

struct SidebarView: View {
    @Binding var selectedModule: ScanModule?
    @EnvironmentObject private var container: DIContainer

    // Для відображення статусу кожного модуля
    @StateObject private var statusTracker = ModuleStatusTracker()

    var body: some View {
        List(selection: $selectedModule) {
            Button("Overview", systemImage: "square.grid.2x2.fill", action: {
                selectedModule = nil
            })
            //Label("Overview", systemImage: "square.grid.2x2.fill").tag(nil as ScanModule?)
           
            ForEach(ModuleCategory.allCases, id: \.self) { category in
                Section(category.rawValue) {
                    ForEach(ScanModule.allCases.filter { $0.category == category }) { module in
                        SidebarRow(
                            module: module,
                            isSelected: selectedModule == module,
                            status: statusTracker.status(for: module)
                        )
                        .tag(module) // 👈 ключова правка
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Mac Assistant")
        .onReceive(container.analyzerCoordinator.$phase) { phase in
            // Можна прокидати статус до tracker
        }
    }
}

// MARK: - SidebarRow
struct SidebarRow: View {
    let module: ScanModule
    let isSelected: Bool
    let status: ModuleStatus

    var body: some View {
        HStack(spacing: 8) {
            // Іконка з кольоровим фоном
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(module.color.opacity(0.15))
                    .frame(width: 26, height: 26)
                Image(systemName: module.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(module.color)
            }

            Text(module.rawValue)
                .font(.system(size: 13))

            Spacer()

            // Статус індикатор
            StatusIndicatorView(status: status)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - StatusIndicatorView
struct StatusIndicatorView: View {
    let status: ModuleStatus

    var body: some View {
        switch status {
        case .idle:
            EmptyView()
        case .running:
            // Пульсуючий жовтий кружок
            Circle()
                .fill(.orange)
                .frame(width: 7, height: 7)
                .modifier(PulsingModifier())
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(.red)
        }
    }
}

// MARK: - PulsingModifier
struct PulsingModifier: ViewModifier {
    @State private var opacity: Double = 1.0

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    opacity = 0.2
                }
            }
    }
}

// MARK: - ModuleStatus
enum ModuleStatus {
    case idle, running, completed, failed
}

// MARK: - ModuleStatusTracker
// Відстежує статус кожного модуля незалежно
class ModuleStatusTracker: ObservableObject {
    @Published private var statuses: [ScanModule: ModuleStatus] = [:]

    func status(for module: ScanModule) -> ModuleStatus {
        statuses[module] ?? .idle
    }

    func set(_ status: ModuleStatus, for module: ScanModule) {
        statuses[module] = status
    }
}
