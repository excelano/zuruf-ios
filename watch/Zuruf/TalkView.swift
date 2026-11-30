// TalkView.swift
// Zuruf
// Author: David M. Anderson
// Built with AI assistance (Claude, Anthropic)

import SwiftUI
import WatchKit

struct TalkView: View {
    let recipient: Recipient
    @EnvironmentObject private var model: AppModel
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    @StateObject private var recorder = Recorder()
    @State private var isPressed = false
    @GestureState private var isHolding = false
    @State private var micDenied = false
    private let demoStartedAt: Date? = DemoMode.has("--demo-recording") ? Date().addingTimeInterval(-4) : nil

    private var isRecording: Bool { recorder.isRecording || demoStartedAt != nil }
    private var startedAt: Date? { recorder.startedAt ?? demoStartedAt }

    var body: some View {
        VStack(spacing: 8) {
            Text(recipient.name)
                .font(.headline)
                .lineLimit(1)
            ZStack {
                if isRecording {
                    Ripples(spread: 0.35)
                }
                Circle()
                    .fill(isRecording ? Color.blue : Color.accentColor)
                Image(systemName: "mic.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(isRecording ? Color.white : Color.black)
            }
            .scaleEffect(isPressed ? 0.94 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isHolding) { _, holding, _ in holding = true }
                    .onEnded { _ in release() }
            )
            footer
        }
        .padding(.horizontal)
        .onChange(of: isHolding) { _, holding in
            if holding {
                press()
            } else if isPressed {
                cancel()
            }
        }
        .onChange(of: isLuminanceReduced) { _, reduced in
            if reduced && isPressed {
                cancel()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: WKApplication.willResignActiveNotification)) { _ in
            if isPressed {
                cancel()
            }
        }
        .onAppear {
            recorder.onFinish = { file in
                WKInterfaceDevice.current().play(.stop)
                model.send(file, to: recipient)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if micDenied {
            Text("Allow the microphone in Settings")
                .font(.footnote)
                .foregroundStyle(.red)
        } else if let startedAt {
            Text(timerInterval: startedAt...startedAt.addingTimeInterval(Recorder.maxDuration), countsDown: false)
                .font(.footnote.monospacedDigit())
        } else {
            Text("Hold to talk")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func press() {
        guard !isPressed else { return }
        isPressed = true
        Task {
            guard await Recorder.requestPermission() else {
                micDenied = true
                return
            }
            guard isPressed else { return }
            ClipPlayer.shared.stop()
            do {
                try recorder.start()
                WKInterfaceDevice.current().play(.start)
            } catch {
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }

    private func release() {
        isPressed = false
        recorder.stop()
    }

    private func cancel() {
        isPressed = false
        if recorder.isRecording {
            recorder.discard()
            WKInterfaceDevice.current().play(.failure)
        }
    }
}
