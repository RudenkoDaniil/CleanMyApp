// OllamaInstaller.swift
// Автоматична установка Ollama + завантаження моделі прямо з додатку.
// Кроки: Resolve URL → Download DMG → Mount → Copy to /Applications → Launch → Pull model

import Foundation
import AppKit

// MARK: - Models

enum OllamaInstallStep: String, CaseIterable {
    case checkingExisting  = "Checking existing installation"
    case downloadingDMG    = "Downloading Ollama"
    case mountingDMG       = "Mounting disk image"
    case copyingApp        = "Installing Ollama.app"
    case unmountingDMG     = "Cleaning up"
    case launchingOllama   = "Launching Ollama"
    case waitingForDaemon  = "Starting Ollama daemon"
    case pullingModel      = "Downloading AI model"
    case done              = "Done"
}

struct OllamaInstallProgress {
    let step: OllamaInstallStep
    let stepProgress: Double
    let totalProgress: Double
    let message: String
}

enum OllamaInstallError: LocalizedError {
    case downloadFailed(underlying: Error?)
    case mountFailed(output: String)
    case copyFailed(underlying: Error?)
    case launchFailed
    case daemonTimeout
    case modelPullFailed(output: String)
    case urlResolveFailed

    var errorDescription: String? {
        switch self {
        case .downloadFailed(let e):    return "Download failed: \(e?.localizedDescription ?? "unknown")"
        case .mountFailed(let o):       return "Failed to mount DMG: \(o)"
        case .copyFailed(let e):        return "Failed to copy Ollama.app: \(e?.localizedDescription ?? "unknown")"
        case .launchFailed:             return "Failed to launch Ollama"
        case .daemonTimeout:            return "Ollama daemon did not start in time"
        case .modelPullFailed(let o):   return "Model pull failed: \(o)"
        case .urlResolveFailed:         return "Could not resolve Ollama download URL"
        }
    }
}

// MARK: - OllamaInstaller

final class OllamaInstaller: @unchecked Sendable {

    private let modelName: String
    private let ollamaAppPath = "/Applications/Ollama.app"

    private let ollamaFallbackURL = URL(
        string: "https://github.com/ollama/ollama/releases/latest/download/Ollama-darwin.zip"
    )!

    private let stepWeights: [OllamaInstallStep: Double] = [
        .checkingExisting: 0.02,
        .downloadingDMG:   0.45,
        .mountingDMG:      0.03,
        .copyingApp:       0.05,
        .unmountingDMG:    0.02,
        .launchingOllama:  0.03,
        .waitingForDaemon: 0.05,
        .pullingModel:     0.35,
        .done:             0.00,
    ]

    // URLSession без таймауту запиту — для великих файлів
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest  = 60
        config.timeoutIntervalForResource = 7200  // 2 години
        // Дозволяємо редиректи явно
        return URLSession(configuration: config)
    }()

    init(modelName: String = "llama3.2") {
        self.modelName = modelName
    }

    // MARK: - Main install entry point

    func install(
        onProgress: @escaping @MainActor (OllamaInstallProgress) -> Void
    ) async throws {

        await send(step: .checkingExisting, stepProgress: 0, message: "Checking...", onProgress: onProgress)
        if isOllamaInstalled() {
            await send(step: .checkingExisting, stepProgress: 1, message: "Ollama already installed", onProgress: onProgress)
        } else {
            let zipURL = try await downloadDMG(from: ollamaFallbackURL, onProgress: onProgress)
            defer { try? FileManager.default.removeItem(at: zipURL) }

            await send(step: .mountingDMG, stepProgress: 0, message: "Extracting...", onProgress: onProgress)
            let extractDir = try extractZIP(at: zipURL)
            defer { try? FileManager.default.removeItem(at: extractDir) }
            await send(step: .mountingDMG, stepProgress: 1, message: "Extracted", onProgress: onProgress)

            await send(step: .copyingApp, stepProgress: 0, message: "Copying to /Applications...", onProgress: onProgress)
            try copyApp(from: extractDir.path)
            await send(step: .copyingApp, stepProgress: 1, message: "Installed successfully", onProgress: onProgress)

            await send(step: .unmountingDMG, stepProgress: 0, message: "Cleaning up...", onProgress: onProgress)
            // unmountDMG більше не потрібен — cleanup через defer вище
            await send(step: .unmountingDMG, stepProgress: 1, message: "Done", onProgress: onProgress)
        }

        await send(step: .launchingOllama, stepProgress: 0, message: "Launching Ollama.app...", onProgress: onProgress)
        try launchOllama()
        await send(step: .launchingOllama, stepProgress: 1, message: "Launched", onProgress: onProgress)

        await send(step: .waitingForDaemon, stepProgress: 0, message: "Waiting for daemon...", onProgress: onProgress)
        try await waitForDaemon(onProgress: onProgress)

        try await pullModel(onProgress: onProgress)

        await send(step: .done, stepProgress: 1, message: "Ollama is ready!", onProgress: onProgress)
    }

    // MARK: - Check existing installation

    func isOllamaInstalled() -> Bool {
        FileManager.default.fileExists(atPath: ollamaAppPath)
    }

    func isModelInstalled() async -> Bool {
        guard let url = URL(string: "http://localhost:11434/api/tags"),
              let (data, resp) = try? await session.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]]
        else { return false }
        return models.contains { ($0["name"] as? String)?.contains(modelName) == true }
    }

    // MARK: - Download DMG

    private func downloadDMG(
        from url: URL,
        onProgress: @escaping @MainActor (OllamaInstallProgress) -> Void
    ) async throws -> URL {
        let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("Ollama-darwin-\(UUID().uuidString).dmg")

            // ← резолвимо URL ДО continuation, бо тут можна await
            let finalURL = (try? await resolveFinalURL(from: url)) ?? url
            print("📥 Downloading from: \(finalURL)")

        return try await withCheckedThrowingContinuation { continuation in
               var request = URLRequest(url: finalURL)
               request.setValue("ClearMyMac/1.0", forHTTPHeaderField: "User-Agent")

               let task = session.downloadTask(with: request) { localURL, response, error in
                if let error = error {
                    continuation.resume(throwing: OllamaInstallError.downloadFailed(underlying: error))
                    return
                }
                guard let localURL = localURL else {
                    continuation.resume(throwing: OllamaInstallError.downloadFailed(underlying: nil))
                    return
                }

                // Перевіряємо HTTP статус
                if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                    print("❌ Download HTTP status: \(http.statusCode)")
                    continuation.resume(throwing: OllamaInstallError.downloadFailed(underlying: nil))
                    return
                }

                do {
                    if FileManager.default.fileExists(atPath: tempURL.path) {
                        try FileManager.default.removeItem(at: tempURL)
                    }
                    try FileManager.default.moveItem(at: localURL, to: tempURL)

                    // Перевіряємо що завантажили реальний DMG (>50MB)
                    let attrs = try FileManager.default.attributesOfItem(atPath: tempURL.path)
                    let size = attrs[.size] as? Int64 ?? 0
                    print("✅ Downloaded DMG size: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")

                    guard size > 50_000_000 else {
                        // Якщо менше 50MB — це не DMG, читаємо що прийшло
                        let content = try? String(contentsOf: tempURL, encoding: .utf8)
                        print("❌ Downloaded content (not a DMG): \(content?.prefix(200) ?? "binary")")
                        throw OllamaInstallError.downloadFailed(underlying: nil)
                    }

                    continuation.resume(returning: tempURL)
                } catch {
                    continuation.resume(throwing: OllamaInstallError.downloadFailed(underlying: error))
                }
            }

            // Прогрес
            let observation = task.progress.observe(\.fractionCompleted) { progress, _ in
                let fraction = progress.fractionCompleted
                let downloaded = ByteCountFormatter.string(
                    fromByteCount: progress.completedUnitCount, countStyle: .file)
                let total = ByteCountFormatter.string(
                    fromByteCount: progress.totalUnitCount, countStyle: .file)
                let msg = progress.totalUnitCount > 0
                    ? "Downloading \(downloaded) / \(total)"
                    : "Downloading \(downloaded)..."

                Task { @MainActor in
                    let p = self.buildProgress(step: .downloadingDMG, stepProgress: fraction, message: msg)
                    onProgress(p)
                }
            }

            task.resume()
            objc_setAssociatedObject(task, &AssociatedKeys.observation, observation, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    private func extractZIP(at zipURL: URL) throws -> URL {
        let extractDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OllamaExtract-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let output = try runProcess(
            "/usr/bin/unzip",
            args: ["-o", zipURL.path, "-d", extractDir.path]
        )
        print("📦 unzip output: \(output.suffix(200))")
        return extractDir
    }
    
    // MARK: - Mount DMG

    private func mountDMG(at dmgURL: URL) throws -> String {
        let output = try runProcess(
            "/usr/bin/hdiutil",
            args: ["attach", dmgURL.path,
                   "-nobrowse",
                   "-readonly",
                   "-noverify",
                   "-noautoopen",
                   "-plist"]
        )

        print("📀 hdiutil output: \(output.prefix(500))")

        guard let data = output.data(using: .utf8),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPoint = entities.compactMap({ $0["mount-point"] as? String }).first
        else {
            throw OllamaInstallError.mountFailed(output: String(output.prefix(200)))
        }

        return mountPoint
    }

    // MARK: - Extract ZIP
 

    // MARK: - Copy app

    private func copyApp(from dir: String) throws {
        let fm = FileManager.default
        
        // Шукаємо Ollama.app рекурсивно
        let enumerator = fm.enumerator(atPath: dir)
        var sourcePath: String?
        while let item = enumerator?.nextObject() as? String {
            if item.hasSuffix("Ollama.app") {
                sourcePath = "\(dir)/\(item)"
                break
            }
        }
        
        guard let source = sourcePath else {
            let contents = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            print("📦 Extract dir contents: \(contents)")
            throw OllamaInstallError.copyFailed(underlying: NSError(
                domain: "OllamaInstaller", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Ollama.app not found. Contents: \(contents)"]
            ))
        }
        
        print("✅ Found Ollama.app at: \(source)")
        let dest = ollamaAppPath
        if fm.fileExists(atPath: dest) { try fm.removeItem(atPath: dest) }
        
        do {
            try fm.copyItem(atPath: source, toPath: dest)
        } catch {
            try copyWithPrivileges(from: source, to: dest)
        }
    }

    private func copyWithPrivileges(from source: String, to dest: String) throws {
        let script = """
        do shell script "cp -R '\(source)' '\(dest)'" with administrator privileges
        """
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let err = error {
            throw OllamaInstallError.copyFailed(underlying: NSError(
                domain: "AppleScript", code: -1,
                userInfo: [NSLocalizedDescriptionKey: err.description]
            ))
        }
    }

    // MARK: - Unmount

    private func unmountDMG(at mountPoint: String) {
        _ = try? runProcess("/usr/bin/hdiutil", args: ["detach", mountPoint, "-quiet"])
    }

    // MARK: - Launch Ollama

    private func launchOllama() throws {
        let appURL = URL(fileURLWithPath: ollamaAppPath)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false

        var launchError: Error?
        let semaphore = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in
            launchError = error
            semaphore.signal()
        }
        semaphore.wait()
        if launchError != nil { throw OllamaInstallError.launchFailed }
    }

    // MARK: - Wait for daemon

    private func waitForDaemon(
        onProgress: @escaping @MainActor (OllamaInstallProgress) -> Void
    ) async throws {
        let maxAttempts = 30
        for attempt in 0..<maxAttempts {
            await send(
                step: .waitingForDaemon,
                stepProgress: Double(attempt) / Double(maxAttempts),
                message: "Waiting for daemon... (\(attempt)s)",
                onProgress: onProgress
            )
            if await isDaemonRunning() {
                await send(step: .waitingForDaemon, stepProgress: 1, message: "Daemon ready", onProgress: onProgress)
                return
            }
            try await Task.sleep(for: .seconds(1))
        }
        throw OllamaInstallError.daemonTimeout
    }

    private func isDaemonRunning() async -> Bool {
        guard let url = URL(string: "http://localhost:11434") else { return false }
        return (try? await session.data(from: url)) != nil
    }

    // MARK: - Pull model

    private func pullModel(
        onProgress: @escaping @MainActor (OllamaInstallProgress) -> Void
    ) async throws {
        await send(step: .pullingModel, stepProgress: 0, message: "Starting model download...", onProgress: onProgress)

        guard let url = URL(string: "http://localhost:11434/api/pull") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["name": modelName, "stream": true])

        let (bytes, response) = try await session.bytes(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw OllamaInstallError.modelPullFailed(output: "HTTP error")
        }

        for try await line in bytes.lines {
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            let status = json["status"] as? String ?? ""

            if let completed = json["completed"] as? Int64,
               let total = json["total"] as? Int64, total > 0 {
                let fraction = Double(completed) / Double(total)
                let doneStr  = ByteCountFormatter.string(fromByteCount: completed, countStyle: .file)
                let totalStr = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
                await send(step: .pullingModel, stepProgress: fraction,
                           message: "\(status): \(doneStr) / \(totalStr)", onProgress: onProgress)
            } else {
                await send(step: .pullingModel, stepProgress: -1, message: status, onProgress: onProgress)
            }

            if status == "success" {
                await send(step: .pullingModel, stepProgress: 1, message: "Model ready", onProgress: onProgress)
                return
            }
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func runProcess(_ executable: String, args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError  = Pipe()
        try p.run()
        p.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }

    private func buildProgress(step: OllamaInstallStep, stepProgress: Double, message: String) -> OllamaInstallProgress {
        let steps = OllamaInstallStep.allCases
        var total = 0.0
        for s in steps {
            let w = stepWeights[s] ?? 0
            if s == step { total += w * max(0, stepProgress); break }
            else { total += w }
        }
        return OllamaInstallProgress(
            step: step,
            stepProgress: max(0, stepProgress),
            totalProgress: min(1, total),
            message: message
        )
    }

    @MainActor
    private func send(
        step: OllamaInstallStep,
        stepProgress: Double,
        message: String,
        onProgress: @escaping @MainActor (OllamaInstallProgress) -> Void
    ) {
        onProgress(buildProgress(step: step, stepProgress: stepProgress, message: message))
    }
    private func resolveFinalURL(from url: URL) async throws -> URL {
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue("ClearMyMac/1.0", forHTTPHeaderField: "User-Agent")
        
        // Вимикаємо автоматичні redirects — хочемо бачити куди редиректять
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        // redirects треба обробляти вручну через delegate
        
        // Простіший спосіб — curl щоб отримати фінальний URL
        let output = try runProcess(
            "/usr/bin/curl",
            args: ["-sI", "-L", "--max-redirs", "10",
                   "-A", "ClearMyMac/1.0",
                   "-w", "%{url_effective}",
                   "-o", "/dev/null",
                   url.absoluteString]
        )
        let finalURLString = output.trimmingCharacters(in: .whitespacesAndNewlines)
        print("✅ Final URL after redirects: \(finalURLString)")
        
        guard let finalURL = URL(string: finalURLString), !finalURLString.isEmpty else {
            return url  // fallback на оригінальний
        }
        return finalURL
    }
}

private enum AssociatedKeys {
    static var observation = "observation"
}
