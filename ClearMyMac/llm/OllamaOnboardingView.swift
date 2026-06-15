// OllamaOnboardingView.swift
// Onboarding екран для установки Ollama — показується коли Ollama не знайдена.
// Показує кроки установки з прогрес-баром і live статусом.

import SwiftUI

// MARK: - OllamaOnboardingView

struct OllamaOnboardingView: View {

    let onComplete: () -> Void

    @StateObject private var vm = OllamaOnboardingViewModel()

    var body: some View {
        VStack(spacing: 0) {
            // Header
            header

            Divider()

            // Content
            if vm.isInstalling {
                installingView
            } else {
                welcomeView
            }
        }
        .frame(width: 580, height: 420)
        .background(.background)
        .onChange(of: vm.isComplete) { complete in
            if complete { onComplete() }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "cpu.fill")
                .font(.system(size: 28))
                .foregroundStyle(.purple)
                .frame(width: 48, height: 48)
                .background(.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 2) {
                Text("AI Assistant Setup")
                    .font(.headline)
                Text("Install local AI — free, private, no subscription")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(20)
    }

    // MARK: - Welcome (before install)

    private var welcomeView: some View {
        VStack(spacing: 24) {
            // What gets installed
            VStack(alignment: .leading, spacing: 12) {
                Text("What will be installed:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                installItem(
                    icon: "arrow.down.circle.fill",
                    color: .blue,
                    title: "Ollama",
                    detail: "~200 MB · Runs AI models locally on your Mac"
                )
                installItem(
                    icon: "brain.fill",
                    color: .purple,
                    title: "Llama 3.2 model",
                    detail: "~2 GB · Meta's open-source language model"
                )
            }
            .padding(16)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))

            // Privacy note
            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(.green)
                Text("Everything runs **locally** on your Mac. No data leaves your computer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer()

            // Action buttons
            HStack {
                Button("Skip for now") {
                    onComplete()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Spacer()

                Button {
                    Task { await vm.startInstall() }
                } label: {
                    Label("Install & Setup", systemImage: "arrow.down.circle.fill")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .controlSize(.large)
            }
        }
        .padding(20)
    }

    private func installItem(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    // MARK: - Installing view

    private var installingView: some View {
        VStack(spacing: 20) {
            // Steps list
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(OllamaInstallStep.allCases, id: \.self) { step in
                        stepRow(step)
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(maxHeight: 200)

            Divider()

            // Current message
            if !vm.currentMessage.isEmpty {
                Text(vm.currentMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Total progress bar
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Overall progress")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(vm.totalProgress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: vm.totalProgress)
                    .tint(.purple)
            }

            // Error
            if let error = vm.error {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                    Spacer()
                    Button("Retry") {
                        Task { await vm.startInstall() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(10)
                .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(20)
    }

    private func stepRow(_ step: OllamaInstallStep) -> some View {
        let state = vm.stepState(for: step)
        return HStack(spacing: 10) {
            stepIcon(state: state)
                .frame(width: 20)

            Text(step.rawValue)
                .font(.subheadline)
                .foregroundStyle(state == .pending ? .tertiary : .primary)

            Spacer()

            if state == .inProgress, vm.stepProgress > 0 {
                Text("\(Int(vm.stepProgress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state)
    }

    @ViewBuilder
    private func stepIcon(state: StepState) -> some View {
        switch state {
        case .pending:
            Circle()
                .strokeBorder(.tertiary, lineWidth: 1.5)
                .frame(width: 18, height: 18)
        case .inProgress:
            ProgressView()
                .scaleEffect(0.7)
                .frame(width: 18, height: 18)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.system(size: 18))
        case .error:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
                .font(.system(size: 18))
        }
    }
}

// MARK: - Step State

enum StepState { case pending, inProgress, done, error }

// MARK: - ViewModel

@MainActor
final class OllamaOnboardingViewModel: ObservableObject {

    @Published var currentStep: OllamaInstallStep?
    @Published var stepProgress: Double = 0
    @Published var totalProgress: Double = 0
    @Published var currentMessage: String = ""
    @Published var error: String?
    @Published var isInstalling = false
    @Published var isComplete = false

    private let installer = OllamaInstaller(modelName: "llama3.2")
    private var completedSteps = Set<OllamaInstallStep>()

    func startInstall() async {
        isInstalling = true
        error = nil
        completedSteps.removeAll()

        do {
            try await installer.install { [weak self] progress in
                guard let self else { return }
                // Оновлюємо попередній крок як done
                if let prev = self.currentStep, prev != progress.step {
                    self.completedSteps.insert(prev)
                }
                self.currentStep   = progress.step
                self.stepProgress  = progress.stepProgress
                self.totalProgress = progress.totalProgress
                self.currentMessage = progress.message

                if progress.step == .done {
                    self.completedSteps.insert(.done)
                    self.isComplete = true
                }
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stepState(for step: OllamaInstallStep) -> StepState {
        if completedSteps.contains(step) { return .done }
        if error != nil && currentStep == step { return .error }
        if currentStep == step { return .inProgress }
        return .pending
    }
}

// MARK: - Preview

#Preview {
    OllamaOnboardingView(onComplete: {})
}
