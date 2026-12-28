import AVFoundation

/// Records and plays voice messages, one at a time.
@MainActor
final class AudioBox: NSObject, AVAudioPlayerDelegate {
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var whenDone: CheckedContinuation<Bool, Never>?

    var isRecording: Bool { recorder != nil }

    func askForMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func startRecording() throws {
        finishPlaying(completed: false)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default)
        try session.setActive(true)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".m4a")
        let recorder = try AVAudioRecorder(url: file, settings: [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 24_000
        ])
        guard recorder.record(forDuration: 60) else { throw URLError(.cannotCreateFile) }
        self.recorder = recorder
    }

    /// Returns the recording, or nil if it was too short to be meant.
    func stopRecording(after seconds: TimeInterval) -> URL? {
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        if seconds < 0.5 {
            recorder.deleteRecording()
            return nil
        }
        return recorder.url
    }

    /// Returns true once played, or false if recording interrupted it.
    func play(_ data: Data) async -> Bool {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        guard let player = try? AVAudioPlayer(data: data) else { return true } // unplayable: skip it
        player.delegate = self
        self.player = player
        return await withCheckedContinuation { continuation in
            whenDone = continuation
            if !player.play() { finishPlaying(completed: false) }
        }
    }

    private func finishPlaying(completed: Bool) {
        player?.stop()
        player = nil
        whenDone?.resume(returning: completed)
        whenDone = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finishPlaying(completed: true) }
    }
}
