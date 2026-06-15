// MARK: - AnalyzerResult
// Базовий протокол для результату будь-якого аналізатора.
// Кожен аналізатор повертає власний конкретний Result-тип,
// але всі вони відповідають цьому протоколу.

import Foundation
import Combine

public protocol AnalyzerResult: Sendable {
    /// Загальний розмір знайдених файлів у байтах (0 якщо не застосовно)
    var totalSize: Int64 { get }
    /// Кількість знайдених елементів
    var itemCount: Int { get }
    /// Час виконання аналізу
    var scanDuration: TimeInterval { get }
    /// Коли був виконаний аналіз
    var scannedAt: Date { get }
}

// MARK: - AnalyzerProgress
public struct AnalyzerProgress: Sendable {
    public let fraction: Double        // 0.0 ... 1.0
    public let currentPath: String?    // поточний файл/папка
    public let itemsProcessed: Int

    public static let zero = AnalyzerProgress(fraction: 0, currentPath: nil, itemsProcessed: 0)
    public static let done = AnalyzerProgress(fraction: 1, currentPath: nil, itemsProcessed: 0)

    public init(fraction: Double, currentPath: String?, itemsProcessed: Int) {
        self.fraction = max(0, min(1, fraction))
        self.currentPath = currentPath
        self.itemsProcessed = itemsProcessed
    }
}

// MARK: - SystemAnalyzer (головний протокол)
// Усі аналізатори реалізують цей протокол.
// associatedtype дозволяє кожному аналізатору мати свій
// строго-типізований результат, зберігаючи спільний інтерфейс.
public protocol SystemAnalyzer: AnyObject, Sendable {
    associatedtype Result: AnalyzerResult

    /// Унікальна назва аналізатора (для логів і кешу)
    var identifier: String { get }

    /// Потік прогресу — оновлюється під час сканування
    var progressSubject: CurrentValueSubject<AnalyzerProgress, Never> { get }

    /// Головний метод — виконує аналіз і повертає результат
    /// Кидає AppError у разі помилки
    func analyze() async throws -> Result

    /// Скасовує поточний аналіз (якщо він виконується)
    func cancel()
}

// MARK: - Default implementations
public extension SystemAnalyzer {
    var progress: AnyPublisher<AnalyzerProgress, Never> {
        progressSubject.eraseToAnyPublisher()
    }

    func updateProgress(fraction: Double, path: String? = nil, items: Int = 0) {
        progressSubject.send(
            AnalyzerProgress(fraction: fraction, currentPath: path, itemsProcessed: items)
        )
    }
}

// MARK: - AnySystemAnalyzer (type erasure)
// Потрібен для зберігання різних аналізаторів в одному масиві
// у AnalyzerCoordinator без втрати типів.
public final class AnySystemAnalyzer<R: AnalyzerResult>: SystemAnalyzer, @unchecked Sendable {
    public let identifier: String
    public let progressSubject: CurrentValueSubject<AnalyzerProgress, Never>

    private let _analyze: () async throws -> R
    private let _cancel: () -> Void

    public init<A: SystemAnalyzer>(_ analyzer: A) where A.Result == R {
        self.identifier = analyzer.identifier
        self.progressSubject = analyzer.progressSubject
        self._analyze = { try await analyzer.analyze() }
        self._cancel = { analyzer.cancel() }
    }

    public func analyze() async throws -> R { try await _analyze() }
    public func cancel() { _cancel() }
}
