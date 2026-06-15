// MARK: - Repository Protocols
// Репозиторії — єдина точка доступу до даних для Use Cases.
// Use Cases залежать від протоколів (не від реалізацій) —
// це дозволяє замінювати реалізації і писати mock-тести.

import Foundation
import Combine

// MARK: FileSystemRepository
public protocol FileSystemRepository: AnyObject, Sendable {

    /// Рекурсивно перелічує файли за вказаним шляхом
    func enumerateFiles(
        at url: URL,
        options: FileEnumerationOptions
    ) async throws -> AsyncThrowingStream<FileItem, Error>

    /// Повертає атрибути конкретного файлу
    func attributes(at url: URL) async throws -> FileAttributes

    /// Переміщує файли в Trash (безпечне видалення)
    func moveToTrash(_ urls: [URL]) async throws -> [URL]

    /// Перманентно видаляє файли (без Trash)
    func delete(_ urls: [URL]) async throws

    /// Розмір директорії рекурсивно
    func directorySize(at url: URL) async throws -> Int64

    /// Перевіряє чи існує файл
    func exists(at url: URL) -> Bool
}

// MARK: SystemInfoRepository
public protocol SystemInfoRepository: AnyObject, Sendable {

    /// Отримує поточне використання RAM
    func memoryUsage() async throws -> MemoryInfo

    /// Отримує інформацію про CPU (load, cores, usage per core)
    func cpuUsage() async throws -> CPUInfo

    /// Інформація про диск (ємність, вільне місце, S.M.A.R.T.)
    func diskInfo(for volume: URL) async throws -> DiskInfo

    /// Список всіх запущених процесів
    func runningProcesses() async throws -> [RunningProcessInfo]

    /// Інформація про батарею (якщо MacBook)
    
}

// MARK: AppRepository
public protocol AppRepository: AnyObject, Sendable {

    /// Усі встановлені застосунки
    func installedApps() async throws -> [AppInfo]

    /// Знаходить залишки після видаленого застосунку
    func findLeftovers(for bundle: String) async throws -> [FileItem]

    /// Видаляє застосунок разом з залишками
    func uninstall(app: AppInfo, removeLeftovers: Bool) async throws
}

// MARK: StartupRepository
public protocol StartupRepository: AnyObject, Sendable {

    /// Всі Login Items + LaunchAgents + LaunchDaemons
    func allStartupItems() async throws -> [StartupItem]

    /// Вмикає/вимикає startup item
    func setEnabled(_ item: StartupItem, enabled: Bool) async throws

    /// Видаляє LaunchAgent plist зі стандартних шляхів
    func removeAgent(_ item: StartupItem) async throws
}

// MARK: PrivacyRepository
protocol PrivacyRepository: AnyObject, Sendable {

    /// Статус кожного дозволу для поточного застосунку
    func permissionStatus(for permission: SystemPermission) async -> PermissionStatus

    /// Список застосунків що мають конкретний дозвіл (через TCC)
    func appsWithPermission(_ permission: SystemPermission) async throws -> [AppPermissionEntry]
}

// MARK: LLMRepository
public protocol LLMRepository: AnyObject, Sendable {

    /// Чи доступний LLM (Ollama запущений, модель завантажена)
    func isAvailable() async -> Bool

    /// Відправляє промпт, отримує відповідь стрімінгом
    func sendMessage(
        systemPrompt: String,
        userMessage: String
    ) -> AsyncThrowingStream<String, Error>

    /// Список доступних моделей
    func availableModels() async throws -> [String]
}

// MARK: ScanCacheRepository
public protocol ScanCacheRepository: AnyObject, Sendable {

    /// Зберігає результат сканування
    func save<T: Codable>(_ result: T, forKey key: String) throws

    /// Завантажує закешований результат
    func load<T: Codable>(forKey key: String, as type: T.Type) throws -> T?

    /// Видаляє кеш конкретного аналізатора
    func invalidate(forKey key: String)

    /// Коли був останній scan для цього ключа
    func lastScanDate(forKey key: String) -> Date?
}
