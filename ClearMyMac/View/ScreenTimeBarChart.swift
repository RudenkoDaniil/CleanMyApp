// ScreenTimeBarChart.swift
// Виправлений chart — показує останні 7 днів включно з сьогодні.
// Клік на день → sheet зі списком додатків.

import SwiftUI

// MARK: - ScreenTimeBarChart

struct ScreenTimeBarChart: View {
    let days: [ScreenTimeDay]  // index 0 = 6 days ago, index 6 = today

    @State private var selectedDay: ScreenTimeDay? = nil
    @State private var hoveredIdx: Int? = nil

    var body: some View {
        let maxVal = max(days.map { $0.minutes }.max() ?? 1, 1)
        
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                let isToday = day.id == 0
                let isHovered = hoveredIdx == i
                let fraction = day.minutes / maxVal
                
                VStack(spacing: 3) {
                    if isHovered && day.minutes > 0 {
                        Text(day.formatted)
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.purple)
                            .transition(.opacity)
                    } else {
                        Text("").font(.system(size: 9))
                    }
                    
                    GeometryReader { geo in
                        VStack(spacing: 0) {
                            Spacer()
                            RoundedRectangle(cornerRadius: 4)
                                .fill(
                                    isToday
                                    ? Color.purple
                                    : isHovered
                                    ? Color.purple.opacity(0.7)
                                    : Color.purple.opacity(0.35)
                                )
                                .frame(height: max(3, geo.size.height * CGFloat(fraction)))
                        }
                    }
                    
                    Text(day.label)
                        .font(.system(size: 9))
                        .foregroundStyle(isToday ? Color.purple : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onHover { hovered in hoveredIdx = hovered ? i : nil }
                .onTapGesture { selectedDay = day }
                .animation(.easeInOut(duration: 0.15), value: isHovered)
            }
        }
        .frame(height: 64)
        .sheet(item: $selectedDay) { day in
            ScreenTimeDaySheet(day: day)
        }
        
    }
    private func formatMinutes(_ m: Double) -> String {
        let h = Int(m) / 60; let min = Int(m) % 60
        if h > 0 { return "\(h)h \(min)m" }
        return "\(min)m"
    }
}
    

// MARK: - ScreenTimeDaySheet

struct ScreenTimeDaySheet: View {
    let day: ScreenTimeDay
    @State private var appUsage: [(name: String, minutes: Double)] = []
    @State private var isLoading = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.label)
                        .font(.headline)
                    Text("Screen time: \(day.formatted)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.bordered)
            }
            .padding(16)

            Divider()

            if isLoading {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                    Text("Loading app usage...")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            } else if appUsage.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "desktopcomputer.slash")
                        .font(.system(size: 32)).foregroundStyle(.secondary)
                    Text("No app usage data available")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("Screen Time data requires Full Disk Access\nor may not be available for this day.")
                        .font(.caption).foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .padding(24)
            } else {
                // App usage list
                let total = appUsage.reduce(0) { $0 + $1.minutes }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(appUsage.enumerated()), id: \.offset) { idx, item in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack(spacing: 12) {
                                // App icon
                                if let appURL = NSWorkspace.shared.urlForApplication(
                                    withBundleIdentifier: item.name) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                                        .resizable().frame(width: 28, height: 28)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                } else {
                                    Image(systemName: "app.fill")
                                        .foregroundStyle(.secondary).frame(width: 28, height: 28)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(friendlyName(item.name))
                                        .font(.system(size: 13, weight: .medium))
                                    // Usage bar
                                    GeometryReader { geo in
                                        let fraction = total > 0
                                            ? CGFloat(item.minutes / total)
                                            : 0
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 2)
                                                .fill(Color.secondary.opacity(0.15))
                                            RoundedRectangle(cornerRadius: 2)
                                                .fill(Color.purple.opacity(0.6))
                                                .frame(width: geo.size.width * fraction)
                                        }
                                    }
                                    .frame(height: 4)
                                }

                                Spacer()

                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(formatMinutes(item.minutes))
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(.purple)
                                    Text(String(format: "%.0f%%", total > 0 ? item.minutes / total * 100 : 0))
                                        .font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                        }
                    }
                    .background(Color(NSColor.controlBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(Color(NSColor.separatorColor).opacity(0.5), lineWidth: 0.5))
                    .padding(16)
                }
            }
        }
        .frame(width: 400, height: 480)
        .task { await loadAppUsage() }
    }

    private func loadAppUsage() async {
        isLoading = true
        let usage = await readAppUsageFromKnowledge(daysAgo: day.id)
        appUsage = usage
        isLoading = false
    }

    private func readAppUsageFromKnowledge(daysAgo: Int) async -> [(name: String, minutes: Double)] {
        return await Task.detached {
            let dbPath = "\(NSHomeDirectory())/Library/Application Support/Knowledge/knowledgeC.db"
            guard FileManager.default.fileExists(atPath: dbPath) else { return [] }

            let cal = Calendar.current
            guard let day     = cal.date(byAdding: .day, value: -daysAgo, to: Date()),
                  let nextDay = cal.date(byAdding: .day, value: 1, to: day)
            else { return [] }

            // Core Data timestamp — seconds since 2001-01-01
            let start = cal.startOfDay(for: day).timeIntervalSinceReferenceDate
            let end   = cal.startOfDay(for: nextDay).timeIntervalSinceReferenceDate

            let sql = """
                SELECT ZOBJECT.ZVALUESTRING,
                       COALESCE(SUM(
                           MIN(ZOBJECT.ZENDDATE, \(end)) - ZOBJECT.ZSTARTDATE
                       ), 0) as duration
                FROM ZOBJECT
                WHERE ZOBJECT.ZSTREAMNAME = '/app/inForeground'
                AND ZOBJECT.ZSTARTDATE >= \(start)
                AND ZOBJECT.ZSTARTDATE < \(end)
                AND ZOBJECT.ZENDDATE > ZOBJECT.ZSTARTDATE
                AND ZOBJECT.ZENDDATE - ZOBJECT.ZSTARTDATE < 3600
                AND ZOBJECT.ZVALUESTRING IS NOT NULL
                AND ZOBJECT.ZVALUESTRING != ''
                GROUP BY ZOBJECT.ZVALUESTRING
                HAVING duration > 30
                ORDER BY duration DESC
                LIMIT 25;
            """

            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
            p.arguments = ["-readonly", "-separator", "|", dbPath, sql]
            let pipe = Pipe()
            p.standardOutput = pipe; p.standardError = Pipe()
            guard (try? p.run()) != nil else { return [] }
            p.waitUntilExit()

            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            var result: [(name: String, minutes: Double)] = []

            for line in out.components(separatedBy: "\n") {
                let parts = line.components(separatedBy: "|")
                guard parts.count == 2 else { continue }
                let name = parts[0].trimmingCharacters(in: .whitespaces)
                let secs = Double(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                guard !name.isEmpty && secs > 30 else { continue }
                result.append((name: name, minutes: secs / 60.0))
            }
            return result
        }.value
    }

    private func friendlyName(_ bundleIDOrName: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIDOrName) {
            return url.deletingPathExtension().lastPathComponent
        }
        return bundleIDOrName.components(separatedBy: ".").last ?? bundleIDOrName
    }

    private func formatMinutes(_ m: Double) -> String {
        let h = Int(m) / 60; let min = Int(m) % 60
        if h > 0 { return "\(h)h \(min)m" }
        return "\(min)m"
    }
}
