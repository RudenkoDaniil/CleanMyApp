// SpinnerView.swift
// Кастомний spinner через Canvas + rotationEffect.
// Замінює ProgressView() який генерує AutoLayout constraint warnings на macOS.

import SwiftUI

struct SpinnerView: View {
    var color: Color = .accentColor
    var size: CGFloat = 16
    var lineWidth: CGFloat = 2

    @State private var rotating = false

    var body: some View {
        ZStack {
            // Track
            Circle()
                .stroke(color.opacity(0.2), lineWidth: lineWidth)

            // Arc
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(rotating ? 360 : 0))
                .animation(.linear(duration: 0.8).repeatForever(autoreverses: false), value: rotating)
        }
        .frame(width: size, height: size)
        .onAppear { rotating = true }
        .onDisappear { rotating = false }
    }
}
