// PrivacyRepository.swift
// Читає статус дозволів через доступні API.
// TCC.db потребує Full Disk Access — без нього повертаємо .notDetermined.

import Foundation
import AVFoundation
import Contacts
import EventKit
import Photos
import AppKit

final class DefaultPrivacyRepository: PrivacyRepository, @unchecked Sendable {

    // MARK: - Permission status for current app
    func permissionStatus(for permission: SystemPermission) async -> PermissionStatus {
        switch permission {
        case .camera:
            return avStatus(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone:
            return avStatus(AVCaptureDevice.authorizationStatus(for: .audio))
        case .contacts:
            return contactsStatus()
        case .calendar:
            return eventKitStatus(for: .event)
        case .reminders:
            return eventKitStatus(for: .reminder)
        case .photos:
            return photosStatus()
        case .fullDiskAccess:
            return checkFullDiskAccess()
        case .accessibility:
            return checkAccessibility()
        case .location:
            return .notDetermined // CLLocationManager потребує окремого модуля
        }
    }

    // MARK: - Apps with permission (via TCC.db)
    // Потребує Full Disk Access. Без нього — повертає порожній масив.
    func appsWithPermission(_ permission: SystemPermission) async throws -> [AppPermissionEntry] {
        let tccPaths: [URL] = [
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db"),
            URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC/TCC.db"),
        ]

        var results: [AppPermissionEntry] = []

        for tccPath in tccPaths {
            guard FileManager.default.fileExists(atPath: tccPath.path) else { continue }

            // Читаємо через SQLite shell (sqlite3 CLI) — не потребує бібліотеки
            let service = tccServiceName(for: permission)
            guard !service.isEmpty else { continue }

            let output = runShellCommand(
                "/usr/bin/sqlite3",
                args: [tccPath.path, "SELECT client, auth_value FROM access WHERE service='\(service)';"]
            )

            for line in output.components(separatedBy: "\n") where !line.isEmpty {
                let parts = line.components(separatedBy: "|")
                guard parts.count >= 2 else { continue }
                let bundleID  = parts[0].trimmingCharacters(in: .whitespaces)
                let authValue = Int(parts[1]) ?? 0

                let status: PermissionStatus = authValue == 2 ? .authorized : .denied

                /*
                results.append(AppPermissionEntry(
                    id: UUID(),
                    appName: displayName(for: bundleID),
                    bundleIdentifier: bundleID,
                    permission: permission,
                    status: status,
                    lastModified: nil
                ))
                 */
            }
        }

        return results
    }

    // MARK: - Private helpers

    private func avStatus(_ status: AVAuthorizationStatus) -> PermissionStatus {
        switch status {
        case .authorized:                return .authorized
        case .denied, .restricted:       return .denied
        case .notDetermined:             return .notDetermined
        @unknown default:                return .notDetermined
        }
    }

    private func contactsStatus() -> PermissionStatus {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized:                return .authorized
        case .denied, .restricted:       return .denied
        case .notDetermined:             return .notDetermined
        @unknown default:                return .notDetermined
        }
    }

    private func eventKitStatus(for type: EKEntityType) -> PermissionStatus {
        switch EKEventStore.authorizationStatus(for: type) {
        case .authorized, .fullAccess:   return .authorized
        case .denied, .restricted:       return .denied
        case .notDetermined, .writeOnly: return .notDetermined
        @unknown default:                return .notDetermined
        }
    }

    private func photosStatus() -> PermissionStatus {
        switch PHPhotoLibrary.authorizationStatus() {
        case .authorized, .limited:      return .authorized
        case .denied, .restricted:       return .denied
        case .notDetermined:             return .notDetermined
        @unknown default:                return .notDetermined
        }
    }

    private func checkFullDiskAccess() -> PermissionStatus {
        // Намагаємось читати захищений файл — якщо вдається, FDA є
        let testPath = "/Library/Application Support/com.apple.TCC/TCC.db"
        return FileManager.default.isReadableFile(atPath: testPath) ? .authorized : .denied
    }

    private func checkAccessibility() -> PermissionStatus {
        let options = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: false] as CFDictionary
        return AXIsProcessTrustedWithOptions(options) ? .authorized : .denied
    }

    private func tccServiceName(for permission: SystemPermission) -> String {
        switch permission {
        case .camera:        return "kTCCServiceCamera"
        case .microphone:    return "kTCCServiceMicrophone"
        case .contacts:      return "kTCCServiceAddressBook"
        case .calendar:      return "kTCCServiceCalendar"
        case .reminders:     return "kTCCServiceReminders"
        case .photos:        return "kTCCServicePhotos"
        case .location:      return "kTCCServiceLocation"
        default:             return ""
        }
    }

    private func displayName(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleID.components(separatedBy: ".").last ?? bundleID
    }

    private func runShellCommand(_ path: String, args: [String]) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError  = Pipe()  // suppress errors

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
