import AVFoundation
import Observation

/// Read-aloud for the reader with the system's speech voices: one utterance per block, from the
/// block you start at to the end. Nothing leaves the device.
@MainActor
@Observable
final class NextReaderSpeech: NSObject {
    enum State: Equatable { case idle, speaking, paused }

    private(set) var state = State.idle
    /// The block being read, for the page to follow.
    private(set) var currentBlock: Int?

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    /// The block index of each queued utterance.
    @ObservationIgnored private var queued: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private var language: String?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Starts reading `blocks` at `index`, or pauses and resumes what is being read.
    func toggle(blocks: [NextReaderBlock], from index: Int, language: String? = nil) {
        switch state {
        case .speaking:
            synthesizer.pauseSpeaking(at: .word)
            state = .paused
        case .paused:
            synthesizer.continueSpeaking()
            state = .speaking
        case .idle:
            start(blocks: blocks, from: index, language: language)
        }
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        queued = [:]
        currentBlock = nil
        state = .idle
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func start(blocks: [NextReaderBlock], from index: Int, language: String?) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        let voice = AVSpeechSynthesisVoice(language: language ?? AVSpeechSynthesisVoice.currentLanguageCode())
        queued = [:]
        let start = min(max(0, index), blocks.count)
        for (offset, block) in blocks[start...].enumerated() {
            let text = block.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            if case .heading = block { utterance.postUtteranceDelay = 0.25 }
            queued[ObjectIdentifier(utterance)] = start + offset
            synthesizer.speak(utterance)
        }
        state = queued.isEmpty ? .idle : .speaking
    }

}

extension NextReaderSpeech: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.began(id: id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id: id) }
    }
}

private extension NextReaderSpeech {
    func began(id: ObjectIdentifier) {
        currentBlock = queued[id]
    }

    func finished(id: ObjectIdentifier) {
        queued[id] = nil
        if queued.isEmpty, state != .idle { stop() }
    }
}
