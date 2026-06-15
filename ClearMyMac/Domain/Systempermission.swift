// MARK: - SystemPermission
// Єдине місце де описані всі системні дозволи.
// PermissionManager використовує цей enum для запитів і перевірок.

import Foundation

enum SystemPermission: String, CaseIterable, Identifiable {
    case fullDiskAccess
    case accessibility
    case camera
    case microphone
    case contacts
    case calendar
    case reminders
    case photos
    case location

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .fullDiskAccess:   return "Full Disk Access"
        case .accessibility:    return "Accessibility"
        case .camera:           return "Camera"
        case .microphone:       return "Microphone"
        case .contacts:         return "Contacts"
        case .calendar:         return "Calendar"
        case .reminders:        return "Reminders"
        case .photos:           return "Photos"
        case .location:         return "Location"
        }
    }

    var systemSettingsURL: URL {
        let base = "x-apple.systempreferences:com.apple.preference.security"
        let anchor: String
        switch self {
        case .fullDiskAccess:   anchor = "Privacy_AllFiles"
        case .accessibility:    anchor = "Privacy_Accessibility"
        case .camera:           anchor = "Privacy_Camera"
        case .microphone:       anchor = "Privacy_Microphone"
        case .contacts:         anchor = "Privacy_Contacts"
        case .calendar:         anchor = "Privacy_Calendars"
        case .reminders:        anchor = "Privacy_Reminders"
        case .photos:           anchor = "Privacy_Photos"
        case .location:         anchor = "Privacy_LocationServices"
        }
        return URL(string: "\(base)?&anchor=\(anchor)")!
    }

    /// Чи є цей дозвіл критичним для базової роботи застосунку
    var isCritical: Bool {
        self == .fullDiskAccess
    }
}
