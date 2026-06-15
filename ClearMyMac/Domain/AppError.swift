// MARK: - AppError
// Централізована система помилок для всього застосунку.
// Кожен шар кидає AppError — ViewModel ніколи не бачить
// низькорівневих POSIXError або IOKit-кодів напряму.

import Foundation

enum AppError: Error, LocalizedError {

    // MARK: Filesystem
    case fileNotFound(path: String)
    case accessDenied(path: String)
    case fileReadFailed(path: String, underlying: Error?)
    case fileDeleteFailed(path: String, underlying: Error?)

    // MARK: Permissions
    case fullDiskAccessRequired
    case permissionDenied(permission: SystemPermission)

    // MARK: Analyzer
    case analyzerFailed(analyzer: String, reason: String)
    case analyzerCancelled
    case analyzerTimeout(analyzer: String)

    // MARK: System
    case ioKitError(code: Int32)
    case syscallFailed(call: String, errno: Int32)
    case unsupportedOSVersion(minimum: String)

    // MARK: AI / LLM
    case ollamaNotInstalled
    case ollamaModelNotFound(model: String)
    case llmRequestFailed(underlying: Error?)
    case llmResponseParsingFailed

    // MARK: Cache
    case cacheReadFailed
    case cacheWriteFailed

    // MARK: - LocalizedError
    var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .accessDenied(let path):
            return "Access denied: \(path)"
        case .fileReadFailed(let path, _):
            return "Cannot read file: \(path)"
        case .fileDeleteFailed(let path, _):
            return "Cannot delete file: \(path)"
        case .fullDiskAccessRequired:
            return "Full Disk Access is required. Please enable it in System Settings → Privacy & Security."
        case .permissionDenied(let p):
            return "Permission denied: \(p.displayName)"
        case .analyzerFailed(let a, let r):
            return "Analyzer '\(a)' failed: \(r)"
        case .analyzerCancelled:
            return "Scan was cancelled."
        case .analyzerTimeout(let a):
            return "Analyzer '\(a)' timed out."
        case .ioKitError(let code):
            return "IOKit error: \(code)"
        case .syscallFailed(let call, let errno):
            return "System call '\(call)' failed with errno \(errno)"
        case .unsupportedOSVersion(let min):
            return "macOS \(min) or later is required."
        case .ollamaNotInstalled:
            return "Ollama is not installed. Please install it from ollama.ai."
        case .ollamaModelNotFound(let model):
            return "AI model '\(model)' is not downloaded. Run: ollama pull \(model)"
        case .llmRequestFailed:
            return "AI assistant request failed."
        case .llmResponseParsingFailed:
            return "Could not parse AI response."
        case .cacheReadFailed:
            return "Failed to read cached scan results."
        case .cacheWriteFailed:
            return "Failed to save scan results to cache."
        }
    }

    /// Чи має сенс показувати кнопку "Open System Settings" для цієї помилки
    var requiresSystemSettingsAction: Bool {
        switch self {
        case .fullDiskAccessRequired, .permissionDenied: return true
        default: return false
        }
    }
}
