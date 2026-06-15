// OllamaLLMRepository.swift
// Реалізація LLMRepository через локальний Ollama daemon.
// Повністю безкоштовно — LLM запускається на Mac користувача.
// Ollama REST API: http://localhost:11434

import Foundation

// MARK: - OllamaLLMRepository
final class OllamaLLMRepository: LLMRepository, @unchecked Sendable {

    private let baseURL = URL(string: "http://localhost:11434")!
    private let modelName: String
    private let session: URLSession

    init(modelName: String = "llama3.2") {
        self.modelName = modelName

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest  = 120
        config.timeoutIntervalForResource = 300
        self.session = URLSession(configuration: config)
    }

    // MARK: - isAvailable
    func isAvailable() async -> Bool {
        let url = baseURL.appendingPathComponent("api/tags")
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }

        // Перевіряємо чи модель завантажена
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let models = json["models"] as? [[String: Any]] {
            return models.contains { model in
                (model["name"] as? String)?.contains(modelName) == true
            }
        }
        return false
    }

    // MARK: - sendMessage (streaming)
    // Ollama підтримує Server-Sent Events (stream: true).
    // Повертаємо AsyncThrowingStream — кожен елемент це черговий токен.
    func sendMessage(
        systemPrompt: String,
        userMessage: String
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let request = try self.buildRequest(
                        system: systemPrompt,
                        user: userMessage
                    )
                    let (bytes, response) = try await self.session.bytes(for: request)

                    guard let httpResp = response as? HTTPURLResponse else {
                        throw AppError.llmRequestFailed(underlying: nil)
                    }

                    if httpResp.statusCode == 404 {
                        throw AppError.ollamaModelNotFound(model: self.modelName)
                    }
                    guard httpResp.statusCode == 200 else {
                        throw AppError.llmRequestFailed(underlying: nil)
                    }

                    // Парсимо NDJSON потік (один JSON об'єкт на рядок)
                    for try await line in bytes.lines {
                        guard !line.isEmpty else { continue }
                        guard let data = line.data(using: .utf8),
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                        else { continue }

                        // Ollama повертає {"response": "...", "done": false}
                        if let token = json["response"] as? String, !token.isEmpty {
                            continuation.yield(token)
                        }

                        if json["done"] as? Bool == true {
                            break
                        }
                    }
                    continuation.finish()

                } catch let err as AppError {
                    continuation.finish(throwing: err)
                } catch {
                    continuation.finish(throwing: AppError.llmRequestFailed(underlying: error))
                }
            }
        }
    }

    // MARK: - availableModels
    func availableModels() async throws -> [String] {
        let url = baseURL.appendingPathComponent("api/tags")
        let (data, _) = try await session.data(from: url)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            throw AppError.llmResponseParsingFailed
        }

        return models.compactMap { $0["name"] as? String }
    }

    // MARK: - Private

    private func buildRequest(system: String, user: String) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("api/generate")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Ollama generate API
        // Для chat-like behavior використовуємо system prompt + user message
        let body: [String: Any] = [
            "model":  modelName,
            "system": system,
            "prompt": user,
            "stream": true,
            "options": [
                "temperature": 0.7,
                "num_predict": 1024,    // max tokens
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

// MARK: - MockLLMRepository (для тестів і preview)
final class MockLLMRepository: LLMRepository, @unchecked Sendable {

    func isAvailable() async -> Bool { true }

    func sendMessage(systemPrompt: String, userMessage: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                let response = "I can see your Mac has some junk files. I recommend starting with the Xcode DerivedData folder — it's usually safe to clean."
                for word in response.split(separator: " ") {
                    try? await Task.sleep(for: .milliseconds(50))
                    continuation.yield(String(word) + " ")
                }
                continuation.finish()
            }
        }
    }

    func availableModels() async throws -> [String] { ["llama3.2"] }
}
