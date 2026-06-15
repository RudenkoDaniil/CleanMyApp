// PermissionRequestView.swift
// macOS не дає Full Disk Access автоматично навіть з entitlement.
// Користувач ЗАВЖДИ має вручну додати застосунок в
// System Settings → Privacy & Security → Full Disk Access.
// Цей View пояснює це і відкриває правильний розділ.

import SwiftUI
import AppKit

// MARK: - FDA check
struct FullDiskAccessChecker {
    /// Перевіряємо FDA спробою прочитати захищений файл
    static var hasAccess: Bool {
        let testPaths = [
            "/Library/Application Support/com.apple.TCC/TCC.db",
            NSHomeDirectory() + "/.Trash",
        ]
        for path in testPaths {
            if FileManager.default.isReadableFile(atPath: path) {
                return true
            }
            // Спробуємо відкрити директорію
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: path),
               !contents.isEmpty {
                return true
            }
        }
        // Глибша перевірка — чи можемо читати Movies
        let movies = NSHomeDirectory() + "/Movies"
        if let _ = try? FileManager.default.contentsOfDirectory(atPath: movies) {
            return true
        }
        return false
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
        )
    }
}

// MARK: - PermissionBannerView
// Показується зверху в ModuleDetailView якщо FDA не надано
struct PermissionBannerView: View {
    @Binding var hasAccess: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 20))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 3) {
                Text("Full Disk Access Required")
                    .font(.system(size: 13, weight: .semibold))
                Text("Without it the scanner cannot see your files. Add MacAssistant in System Settings → Privacy → Full Disk Access, then relaunch.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            VStack(spacing: 6) {
                Button("Open Settings") {
                    FullDiskAccessChecker.openSystemSettings()
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)

                Button("Check Again") {
                    hasAccess = FullDiskAccessChecker.hasAccess
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        )
    }
}
