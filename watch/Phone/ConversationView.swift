// ConversationView.swift
// Phone
// Author: David M. Anderson
// Built with AI assistance (Claude, Anthropic)

import SwiftUI

struct ConversationView: View {
    let recipient: Recipient
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var outbox = AppModel.shared.outbox

    private var items: [ConversationItem] {
        model.clips?.conversation(with: recipient) ?? []
    }

    private var pending: [Outbox.Item] {
        outbox.items.filter { $0.recipient == recipient }
    }

    private var isGroup: Bool {
        if case .group = recipient { true } else { false }
    }

    // The newest message, which the conversation keeps in view.
    private var latestID: String? {
        pending.last?.id.uuidString ?? items.last?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(items) { item in
                    switch item {
                    case .received(let clip):
                        ReceivedBubble(clip: clip, showsSender: isGroup)
                            .swipeActions {
                                if clip.playedAt == nil {
                                    Button("Mark as Read", systemImage: "envelope.open") {
                                        Task { await model.markPlayed(clip.id) }
                                    }
                                    .tint(.accentColor)
                                }
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    Task { await model.deleteClip(clip.id) }
                                }
                            }
                    case .sent(let clip):
                        SentBubble(clip: clip, isGroup: isGroup)
                    }
                }
                .conversationRow()
                ForEach(pending) { item in
                    PendingBubble()
                        .id(item.id.uuidString)
                }
                .conversationRow()
            }
            .listStyle(.plain)
            .task {
                // After the first layout pass, so the talk bar's inset is counted.
                await Task.yield()
                scrollToLatest(proxy)
            }
            .onChange(of: latestID) {
                withAnimation { scrollToLatest(proxy) }
            }
        }
        .overlay {
            if items.isEmpty && pending.isEmpty {
                Text("No messages")
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .safeAreaInset(edge: .bottom) {
            TalkBar(recipient: recipient)
        }
        .navigationTitle(recipient.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await model.refresh()
        }
    }

    private func scrollToLatest(_ proxy: ScrollViewProxy) {
        if let latestID {
            proxy.scrollTo(latestID, anchor: .bottom)
        }
    }
}

private struct ReceivedBubble: View {
    let clip: ReceivedClip
    let showsSender: Bool
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var transcripts = Transcripts.shared
    @State private var showsReactions = false

    private var myReaction: String? {
        model.account.flatMap { clip.reaction(of: $0.userID) }
    }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                if showsSender {
                    Text(clip.senderName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        PlayButton(clipID: clip.id)
                        Text(clipLength(clip.durationMs))
                            .monospacedDigit()
                        if clip.playedAt == nil {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 8, height: 8)
                        }
                    }
                    if let transcript = transcripts.texts[clip.id], !transcript.isEmpty {
                        Text(transcript)
                    } else if transcripts.transcribingClipID == clip.id {
                        Text("Transcribing…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                .onLongPressGesture(minimumDuration: 0.35) {
                    showsReactions = true
                }
                .sensoryFeedback(.impact, trigger: showsReactions) { _, shows in shows }
                .popover(isPresented: $showsReactions) {
                    ReactionBar(selected: myReaction) { emoji in
                        showsReactions = false
                        react(emoji)
                    }
                    .presentationCompactAdaptation(.popover)
                }
                .reactions(clip.reactions, on: .trailing)
                .accessibilityActions {
                    ForEach(ReactionPalette.emoji, id: \.self) { emoji in
                        Button(myReaction == emoji ? "Remove \(emoji)" : "React \(emoji)") {
                            react(emoji)
                        }
                    }
                }
                Text(clipTime(clip.createdAt))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 60)
        }
    }

    private func react(_ emoji: String) {
        Task { await model.react(emoji, to: clip.id) }
    }
}

private struct PlayButton: View {
    let clipID: String
    @ObservedObject private var player = ClipPlayer.shared

    var body: some View {
        if player.loadingClipID == clipID {
            ProgressView()
                .frame(width: 28, height: 28)
        } else if player.playingClipID == clipID {
            Button("Stop", systemImage: "stop.circle.fill") {
                player.stop()
            }
            .labelStyle(.iconOnly)
            .font(.title)
            .buttonStyle(.borderless)
        } else {
            Button("Play", systemImage: "play.circle.fill") {
                player.play(clipID: clipID, attachment: nil, category: .playback)
            }
            .labelStyle(.iconOnly)
            .font(.title)
            .buttonStyle(.borderless)
        }
    }
}

private struct SentBubble: View {
    let clip: SentClip
    let isGroup: Bool
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var transcripts = Transcripts.shared

    var body: some View {
        HStack {
            Spacer(minLength: 60)
            VStack(alignment: .trailing, spacing: 4) {
                OutgoingShape(clipID: clip.id, text: clipLength(clip.durationMs), transcript: transcripts.texts[clip.id])
                    .reactions(clip.reactions, on: .leading)
                Text("\(clipTime(clip.createdAt)) · \(playedSummary)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var playedSummary: String {
        guard isGroup else {
            return clip.playedBy.isEmpty ? "Not played yet" : "Played"
        }
        let names = clip.playedBy.compactMap { model.contacts?.name(ofUser: $0.userId) }
        return names.isEmpty ? "Not played yet" : "Played by " + names.formatted(.list(type: .and))
    }
}

private struct PendingBubble: View {
    var body: some View {
        HStack {
            Spacer(minLength: 60)
            VStack(alignment: .trailing, spacing: 4) {
                OutgoingShape(clipID: nil, text: "Sending…", transcript: nil)
                    .opacity(0.6)
                Text("Waiting to send")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// A clip still waiting to send has no audio on the server to play.
private struct OutgoingShape: View {
    let clipID: String?
    let text: String
    let transcript: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let clipID {
                HStack(spacing: 10) {
                    PlayButton(clipID: clipID)
                        .tint(.black)
                    Text(text)
                        .monospacedDigit()
                }
            } else {
                Label(text, systemImage: "mic.fill")
                    .monospacedDigit()
            }
            if let transcript, !transcript.isEmpty {
                Text(transcript)
            }
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct TalkBar: View {
    let recipient: Recipient
    @EnvironmentObject private var model: AppModel
    @StateObject private var recorder = Recorder()
    @State private var isPressed = false
    @GestureState private var isHolding = false
    @State private var micDenied = false
    private let demoStartedAt: Date? = DemoMode.has("--demo-recording") ? Date().addingTimeInterval(-4) : nil

    private var isRecording: Bool { recorder.isRecording || demoStartedAt != nil }
    private var startedAt: Date? { recorder.startedAt ?? demoStartedAt }

    var body: some View {
        VStack(spacing: 6) {
            // A fixed height, so the bar keeps its size and the conversation
            // above it stays put when recording starts; drawn above the
            // ripples, which spread over it.
            footer
                .frame(height: 28)
                .zIndex(1)
            ZStack {
                if isRecording {
                    Ripples(spread: 1.0)
                }
                Circle()
                    .fill(isRecording ? Color.blue : Color.accentColor)
                Image(systemName: "mic.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(isRecording ? Color.white : Color.black)
            }
            .frame(width: 76, height: 76)
            .scaleEffect(isPressed ? 0.94 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isHolding) { _, holding, _ in holding = true }
                    .onEnded { _ in release() }
            )
            .accessibilityLabel("Hold to talk")
        }
        .onChange(of: isHolding) { _, holding in
            if holding {
                press()
            } else if isPressed {
                cancel()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            if isPressed {
                cancel()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.bar)
        .sensoryFeedback(trigger: recorder.isRecording) { _, isRecording in
            isRecording ? .start : .stop
        }
        .onAppear {
            recorder.onFinish = { file in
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
                .font(.title3.bold().monospacedDigit())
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
            try? recorder.start()
        }
    }

    private func release() {
        isPressed = false
        recorder.stop()
    }

    private func cancel() {
        isPressed = false
        recorder.discard()
    }
}

private extension View {
    // Bubbles sit on the background with no separators, as in Messages.
    func conversationRow() -> some View {
        listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }
}

private func clipLength(_ durationMs: Int) -> String {
    Duration.milliseconds(durationMs).formatted(.time(pattern: .minuteSecond))
}

// Clips last seven days, so a weekday tells older ones apart.
private func clipTime(_ date: Date) -> String {
    Calendar.current.isDateInToday(date)
        ? date.formatted(.dateTime.hour().minute())
        : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
}
