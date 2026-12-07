// Recorder.swift
// AppCore
// Author: David M. Anderson
// Built with AI assistance (Claude, Anthropic)

import AVFoundation

@MainActor
final class Recorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let maxDuration: TimeInterval = 60
    static let minDuration: TimeInterval = 0.5

    @Published private(set) var isRecording = false
    @Published private(set) var startedAt: Date?

    // Called with the finished file, also when the recording stops at the length limit.
    var onFinish: ((URL) -> Void)?
    private var recorder: AVAudioRecorder?

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start() throws {
        guard recorder?.isRecording != true else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .default)
        try session.setActive(true)
        do {
            recorder = try makeRecorder()
        } catch {
            try? session.setActive(false)
            throw error
        }
        isRecording = true
        startedAt = Date()
    }

    private func makeRecorder() throws -> AVAudioRecorder {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("m4a")
        let recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 22_050,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ])
        recorder.delegate = self
        guard recorder.record(forDuration: Self.maxDuration) else {
            throw NSError(domain: "Zuruf.Recorder", code: 1)
        }
        return recorder
    }

    func stop() {
        recorder?.stop()
    }

    func discard() {
        guard let recorder else { return }
        recorder.delegate = nil
        recorder.stop()
        recorder.deleteRecording()
        reset()
    }

    private func reset() {
        isRecording = false
        startedAt = nil
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    // The callback comes some 170 ms after stop(), so a new recording may have
    // started in the meantime; only the current recorder's finish resets.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let file = recorder.url
        Task { @MainActor in
            if self.recorder === recorder {
                reset()
            }
            if flag && Self.duration(of: file) >= Self.minDuration {
                onFinish?(file)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private static func duration(of file: URL) -> TimeInterval {
        guard let audio = try? AVAudioFile(forReading: file) else { return 0 }
        return Double(audio.length) / audio.fileFormat.sampleRate
    }
}
