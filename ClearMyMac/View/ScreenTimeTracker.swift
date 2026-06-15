// ScreenTimeTracker.swift
// Screen time via pmset -g log — парсимо wake/sleep події.
// Не потребує FDA, SIP або спеціальних entitlements.

import Foundation

// MARK: - ScreenTimeDay

struct ScreenTimeDay: Identifiable {
    let id: Int          // daysAgo: 0 = today
    let date: Date
    let minutes: Double
    var label: String {
        if id == 0 { return "Today" }
        if id == 1 { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: date)
    }
    var formatted: String {
        let h = Int(minutes) / 60
        let m = Int(minutes) % 60
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }
}

// MARK: - ScreenTimeTracker

final class ScreenTimeTracker {

    // Читаємо pmset -g log і парсимо sleep/wake events
    // щоб порахувати скільки дисплей був активний кожного дня
    func readWeek() async -> [ScreenTimeDay] {
        return await Task.detached {
            let log = self.readPmsetLog()
            guard !log.isEmpty else {
                return self.emptyWeek()
            }
            let events = self.parseEvents(from: log)
            return self.calculateDailyTime(from: events)
        }.value
    }

    // MARK: - Parse pmset log

    private struct DisplayEvent {
        let date: Date
        let isWake: Bool  // true = screen on, false = screen off
    }

    private func readPmsetLog() -> String {
        // Читаємо лог за останні 7 днів через -startDate
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM/dd/yyyy"
        let startDate = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
        let startStr = formatter.string(from: startDate)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g", "log", "-startdate", startStr]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()

        guard (try? p.run()) != nil else { return "" }

        // Читаємо поступово щоб не обрізати великий вивід
        var result = ""
        let handle = pipe.fileHandleForReading
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            result += String(data: chunk, encoding: .utf8) ?? ""
            if p.isRunning { Thread.sleep(forTimeInterval: 0.1) } else { break }
        }
        // Дочитуємо залишок після завершення процесу
        let remaining = handle.readDataToEndOfFile()
        result += String(data: remaining, encoding: .utf8) ?? ""

        p.waitUntilExit()

        let allLines = result.components(separatedBy: "\n")
        let displayLines = allLines.filter { $0.contains("Display is turned") }
        print("📱 Total lines: \(allLines.count), Display events: \(displayLines.count)")
        displayLines.prefix(3).forEach { print("  >>>\($0)<<<") }

        return result
    }

    private func parseEvents(from log: String) -> [DisplayEvent] {
        var events: [DisplayEvent] = []
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // pmset format: "2026-06-03 11:22:52 +0200"
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"

        for line in log.components(separatedBy: "\n") {
            let isWake  = line.contains("Display is turned on")
            let isSleep = line.contains("Display is turned off")
            guard isWake || isSleep else { continue }

            // Перші 25 символів завжди дата: "2026-06-03 11:22:52 +0200"
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 25 else { continue }
            let dateStr = String(trimmed.prefix(25))

            guard let date = formatter.date(from: dateStr) else { continue }
            events.append(DisplayEvent(date: date, isWake: isWake))
        }

        return events.sorted { $0.date < $1.date }
    }

    // MARK: - Calculate daily time

    private func calculateDailyTime(from events: [DisplayEvent]) -> [ScreenTimeDay] {
        let cal = Calendar.current
        var dailySeconds: [Int: Double] = [:]  // daysAgo → seconds

        var lastWake: Date? = nil

        for event in events {
            // Визначаємо daysAgo для цієї події
            let daysAgo = cal.dateComponents([.day], from: event.date, to: Date()).day ?? 0
            guard daysAgo >= 0 && daysAgo <= 6 else { continue }

            if event.isWake {
                lastWake = event.date
            } else if let wake = lastWake {
                // Екран погас — рахуємо тривалість
                let duration = event.date.timeIntervalSince(wake)
                // Санітізація: ігноруємо > 12 годин (Mac заснув без sleep event)
                guard duration > 0 && duration < 43200 else {
                    lastWake = nil
                    continue
                }

                // Розподіляємо час по днях якщо сесія перетинає опівніч
                var remaining = duration
                var currentDate = wake

                while remaining > 0 {
                    let dayAgo = cal.dateComponents([.day], from: currentDate, to: Date()).day ?? 0
                    guard dayAgo >= 0 && dayAgo <= 6 else { break }

                    // Скільки часу до кінця поточного дня
                    let endOfDay = cal.startOfDay(
                        for: cal.date(byAdding: .day, value: 1, to: currentDate) ?? currentDate)
                    let tillEndOfDay = endOfDay.timeIntervalSince(currentDate)

                    let chunk = min(remaining, tillEndOfDay)
                    dailySeconds[dayAgo, default: 0] += chunk
                    remaining -= chunk
                    currentDate = endOfDay
                }

                lastWake = nil
            }
        }

        // Якщо зараз екран активний (немає sleep після останнього wake)
        if let wake = lastWake {
            let now = Date()
            let duration = now.timeIntervalSince(wake)
            if duration > 0 && duration < 43200 {
                let daysAgo = cal.dateComponents([.day], from: wake, to: now).day ?? 0
                if daysAgo >= 0 && daysAgo <= 6 {
                    dailySeconds[daysAgo, default: 0] += duration
                }
            }
        }

        // Будуємо результат: index 0 = 6 days ago, index 6 = today
        return (0..<7).map { i in
            let daysAgo = 6 - i
            let date = cal.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
            let minutes = (dailySeconds[daysAgo] ?? 0) / 60.0
            return ScreenTimeDay(id: daysAgo, date: date, minutes: minutes)
        }
    }

    private func emptyWeek() -> [ScreenTimeDay] {
        let cal = Calendar.current
        return (0..<7).map { i in
            let daysAgo = 6 - i
            let date = cal.date(byAdding: .day, value: -daysAgo, to: Date()) ?? Date()
            return ScreenTimeDay(id: daysAgo, date: date, minutes: 0)
        }
    }
}
