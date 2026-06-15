// MacAssistantApp.swift
// Точка входу SwiftUI застосунку.
// Замінює AppDelegate-based lifecycle на сучасний SwiftUI @main.
// DIContainer створюється тут один раз і живе протягом всього lifecycle.

import SwiftUI

@main
struct MacAssistantApp: App {

    // Єдиний контейнер залежностей для всього застосунку
    @StateObject private var container = DIContainer()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .withDIContainer(container)
                .frame(minWidth: 900, minHeight: 600)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}   // прибираємо "New Window"
        }
    }
}
