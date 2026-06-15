// SecurityResultView.swift
// Детальний security dashboard з поясненнями, кнопками виправлення і додатковими перевірками.

import SwiftUI
import AppKit

// MARK: - Extended SecurityCheckResult

extension SecurityCheckResult {

    struct CheckItem {
        let id: String
        let name: String
        let enabled: Bool
        let weight: Int          // вага в scoring (сума = 100)
        let category: String
        let whatItDoes: String   // просте пояснення для юзера
        let riskIfOff: String    // що станеться якщо вимкнено
        let howToFix: String     // як виправити
        let settingsURL: URL?
        let canAutoFix: Bool
    }

    var checkItems: [CheckItem] { [
        CheckItem(
            id: "filevault",
            name: "FileVault Encryption",
            enabled: fileVaultEnabled,
            weight: 30,
            category: "Data Protection",
            whatItDoes: "Encrypts your entire disk. Without it, anyone with physical access to your Mac can read all your files — even without your password.",
            riskIfOff: "If your Mac is stolen or lost, all files, passwords, photos, and documents are readable without any password.",
            howToFix: "Go to System Settings → Privacy & Security → FileVault → Turn On FileVault.",
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?FDE"),
            canAutoFix: false
        ),
        CheckItem(
            id: "firewall",
            name: "Firewall",
            enabled: firewallEnabled,
            weight: 20,
            category: "Network Protection",
            whatItDoes: "Blocks unauthorized incoming network connections to your Mac. Prevents other devices on the same network from connecting to your apps.",
            riskIfOff: "On public Wi-Fi (café, airport), other devices can attempt to connect to services running on your Mac.",
            howToFix: "System Settings → Network → Firewall → Turn On.",
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Firewall"),
            canAutoFix: false
        ),
        CheckItem(
            id: "gatekeeper",
            name: "Gatekeeper",
            enabled: gatekeeperEnabled,
            weight: 20,
            category: "App Safety",
            whatItDoes: "Verifies that apps you download are from identified developers and haven't been tampered with. Blocks malware disguised as legitimate apps.",
            riskIfOff: "Any app from the internet can run without verification — malware, ransomware, and spyware can install silently.",
            howToFix: "Open Terminal and run: sudo spctl --master-enable",
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?General"),
            canAutoFix: false
        ),
        CheckItem(
            id: "sip",
            name: "System Integrity Protection",
            enabled: sipEnabled,
            weight: 20,
            category: "System Protection",
            whatItDoes: "Prevents even root-level processes from modifying critical system files. Protects your OS from being corrupted by malware or bad software.",
            riskIfOff: "Malware can modify system files, install persistent backdoors, and survive a reinstall. Only disable SIP for specific developer tasks.",
            howToFix: "Restart in Recovery Mode (hold ⌘R on Intel or hold power on Apple Silicon), open Terminal, run: csrutil enable",
            settingsURL: nil,
            canAutoFix: false
        ),
        CheckItem(
            id: "autoupdate",
            name: "Automatic Updates",
            enabled: autoUpdateEnabled,
            weight: 10,
            category: "Patch Management",
            whatItDoes: "Automatically downloads and installs security patches. Apple regularly fixes vulnerabilities that are actively exploited in the wild.",
            riskIfOff: "Known security vulnerabilities in macOS remain unpatched on your system. Attackers target outdated systems.",
            howToFix: "System Settings → General → Software Update → Enable automatic updates.",
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.preferences.softwareupdate"),
            canAutoFix: false
        ),
    ]}

    var scoreBreakdown: [(name: String, earned: Int, max: Int)] {
        checkItems.map { (name: $0.name, earned: $0.enabled ? $0.weight : 0, max: $0.weight) }
    }

    var scoreLabel: String {
        switch securityScore {
        case 90...100: return "Excellent"
        case 70..<90:  return "Good"
        case 50..<70:  return "Fair"
        default:       return "At Risk"
        }
    }

    var scoreColor: Color {
        switch securityScore {
        case 90...100: return .green
        case 70..<90:  return .blue
        case 50..<70:  return .orange
        default:       return .red
        }
    }
}

// MARK: - SecurityResultView

struct SecurityResultView: View {
    let result: SecurityCheckResult
    @State private var expandedItem: String? = nil
    @State private var showingFixFor: SecurityCheckResult.CheckItem? = nil

    var failedItems: [SecurityCheckResult.CheckItem] {
        result.checkItems.filter { !$0.enabled }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {

                // MARK: Score Header
                scoreHeader
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                // MARK: Quick fix banner (якщо є проблеми)
                if !failedItems.isEmpty {
                    issuesBanner
                        .padding(.horizontal, 16)
                }

                // MARK: Checks list
                VStack(alignment: .leading, spacing: 8) {
                    Text("SECURITY CHECKS")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .tracking(0.8)
                        .padding(.horizontal, 16)

                    VStack(spacing: 0) {
                        ForEach(Array(result.checkItems.enumerated()), id: \.element.id) { idx, item in
                            if idx > 0 { Divider().padding(.leading, 56) }
                            checkRow(item)
                        }
                    }
                    .background(Color(NSColor.controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                    .padding(.horizontal, 16)
                }

                // MARK: Score breakdown
                scoreBreakdown
                    .padding(.horizontal, 16)

                // MARK: What each item means (educational)
                securityGuide
                    .padding(.horizontal, 16)

                Spacer(minLength: 24)
            }
        }
        .sheet(item: Binding(
            get: { showingFixFor },
            set: { showingFixFor = $0 }
        )) { item in
            FixSheet(item: item)
        }
    }

    // MARK: - Score Header

    private var scoreHeader: some View {
        HStack(spacing: 20) {
            // Score ring
            ZStack {
                Circle()
                    .stroke(Color.secondary.opacity(0.15), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: CGFloat(result.securityScore) / 100)
                    .stroke(result.scoreColor,
                            style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.8), value: result.securityScore)
                VStack(spacing: 0) {
                    Text("\(result.securityScore)")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(result.scoreColor)
                    Text("/ 100")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 90, height: 90)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(result.scoreLabel)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(result.scoreColor)
                    Text("Security Score")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }

                Text(scoreDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    let passed = result.checkItems.filter { $0.enabled }.count
                    let total  = result.checkItems.count
                    Text("\(passed)/\(total) checks passed")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(passed == total ? .green : .orange)
                }
            }
        }
    }

    private var scoreDescription: String {
        switch result.securityScore {
        case 90...100: return "Your Mac is well protected. Keep it up."
        case 70..<90:  return "Good security posture with minor improvements possible."
        case 50..<70:  return "Some important protections are disabled. Address them soon."
        default:       return "Critical security features are off. Your Mac is vulnerable."
        }
    }

    // MARK: - Issues Banner

    private var issuesBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(.orange)
                Text("\(failedItems.count) issue\(failedItems.count == 1 ? "" : "s") found")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            ForEach(failedItems, id: \.id) { item in
                Button {
                    showingFixFor = item
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.right.circle.fill")
                            .foregroundStyle(.orange.opacity(0.7))
                            .font(.system(size: 14))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Fix \(item.name)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.primary)
                            Text(item.riskIfOff)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(10)
                    .background(Color.orange.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(Color.orange.opacity(0.2), lineWidth: 1))
    }

    // MARK: - Check Row

    private func checkRow(_ item: SecurityCheckResult.CheckItem) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandedItem = expandedItem == item.id ? nil : item.id
                }
            } label: {
                HStack(spacing: 12) {
                    // Status icon
                    ZStack {
                        Circle()
                            .fill(item.enabled ? Color.green.opacity(0.12) : Color.red.opacity(0.12))
                            .frame(width: 36, height: 36)
                        Image(systemName: item.enabled ? "checkmark.shield.fill" : "xmark.shield.fill")
                            .foregroundStyle(item.enabled ? .green : .red)
                            .font(.system(size: 16))
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                        Text(item.category)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    // Weight badge
                    Text("+\(item.weight)pts")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(item.enabled ? .green : Color.secondary.opacity(0.5))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((item.enabled ? Color.green : Color.secondary).opacity(0.1))
                        .clipShape(Capsule())

                    Text(item.enabled ? "ON" : "OFF")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.enabled ? .green : .red)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((item.enabled ? Color.green : Color.red).opacity(0.12))
                        .clipShape(Capsule())

                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expandedItem == item.id ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .buttonStyle(.plain)

            // Expanded detail
            if expandedItem == item.id {
                VStack(alignment: .leading, spacing: 12) {
                    Divider()

                    // What it does
                    VStack(alignment: .leading, spacing: 4) {
                        Label("What it does", systemImage: "info.circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(item.whatItDoes)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Risk if off
                    if !item.enabled {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Risk", systemImage: "exclamationmark.triangle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                            Text(item.riskIfOff)
                                .font(.system(size: 12))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        // Fix button
                        HStack {
                            Spacer()
                            Button {
                                showingFixFor = item
                            } label: {
                                Label("How to fix", systemImage: "wrench.and.screwdriver")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)

                            if let url = item.settingsURL {
                                Button {
                                    NSWorkspace.shared.open(url)
                                } label: {
                                    Label("Open Settings", systemImage: "gear")
                                        .font(.caption.weight(.semibold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                .background(item.enabled
                    ? Color.green.opacity(0.03)
                    : Color.orange.opacity(0.04))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Score Breakdown

    private var scoreBreakdown: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SCORE BREAKDOWN")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .tracking(0.8)

            VStack(spacing: 8) {
                ForEach(result.scoreBreakdown, id: \.name) { item in
                    HStack(spacing: 10) {
                        Text(item.name)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 180, alignment: .leading)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color.secondary.opacity(0.15))
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(item.earned > 0 ? Color.green : Color.red.opacity(0.3))
                                    .frame(width: geo.size.width * CGFloat(item.max) / 100)
                                if item.earned > 0 {
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(Color.green)
                                        .frame(width: geo.size.width * CGFloat(item.earned) / 100)
                                }
                            }
                        }
                        .frame(height: 6)

                        Text("\(item.earned)/\(item.max)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(item.earned == item.max ? .green : .secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                }
            }
        }
    }

    // MARK: - Security Guide

    private var securityGuide: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("WHY THIS MATTERS")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .tracking(0.8)

            VStack(spacing: 8) {
                guideCard(
                    icon: "lock.fill",
                    color: .blue,
                    title: "Encryption protects your data at rest",
                    body: "FileVault ensures that if someone steals your Mac, they can't read your files without the password — even by removing the drive."
                )
                guideCard(
                    icon: "network.badge.shield.half.filled",
                    color: .green,
                    title: "Firewall protects against network intrusion",
                    body: "Especially important on public networks like airport or café Wi-Fi, where attackers scan for open ports."
                )
                guideCard(
                    icon: "checkmark.seal.fill",
                    color: .purple,
                    title: "Gatekeeper + SIP stop malware",
                    body: "Together they verify app authenticity and prevent any software — even with admin rights — from modifying your OS."
                )
            }
        }
    }

    private func guideCard(icon: String, color: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(body)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Fix Sheet

struct FixSheet: View {
    let item: SecurityCheckResult.CheckItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 14) {
                Image(systemName: "xmark.shield.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                    Text(item.category)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.bordered)
            }
            .padding(20)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {

                    // Risk
                    VStack(alignment: .leading, spacing: 6) {
                        Label("The Risk", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(item.riskIfOff)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .background(Color.orange.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    // How to fix
                    VStack(alignment: .leading, spacing: 6) {
                        Label("How to Fix", systemImage: "wrench.and.screwdriver.fill")
                            .font(.subheadline.weight(.semibold))
                        Text(item.howToFix)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // Open settings button
                    if let url = item.settingsURL {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("Open System Settings", systemImage: "gear")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.large)
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 460, height: 360)
    }
}

// MARK: - Identifiable conformance for sheet

extension SecurityCheckResult.CheckItem: Identifiable {}
