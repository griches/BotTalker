import AVFoundation
import os

private let log = Logger(subsystem: "BotTalker", category: "SpeechQueue")

@Observable
@MainActor
class SpeechQueue: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var spokenText: String = ""
    private(set) var hasSpoken: Bool = false

    private var synthesizer: AVSpeechSynthesizer!
    private var queue: [String] = []
    private var isSpeaking = false
    private var waitContinuation: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
    }

    func enqueue(_ text: String) {
        log.info("Enqueuing: '\(text)' (queue size: \(self.queue.count), isSpeaking: \(self.isSpeaking))")
        queue.append(text)
        if !isSpeaking {
            speakNext()
        }
    }

    func stopSpeaking() {
        log.info("Stopping all speech")
        queue.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        waitContinuation?.resume()
        waitContinuation = nil
    }

    func reset() {
        log.info("Resetting speech queue")
        stopSpeaking()
        spokenText = ""
        hasSpoken = false
    }

    func waitUntilDone() async {
        if !isSpeaking && queue.isEmpty {
            log.info("waitUntilDone: nothing to wait for")
            return
        }
        log.info("waitUntilDone: waiting... (isSpeaking: \(self.isSpeaking), queue: \(self.queue.count))")
        await withCheckedContinuation { cont in
            self.waitContinuation = cont
        }
        log.info("waitUntilDone: done")
    }

    private func speakNext() {
        guard !queue.isEmpty else {
            log.info("Speech queue empty")
            isSpeaking = false
            waitContinuation?.resume()
            waitContinuation = nil
            return
        }

        let text = queue.removeFirst()
        isSpeaking = true
        hasSpoken = true

        if !spokenText.isEmpty {
            spokenText += " "
        }
        spokenText += text
        log.info("Speaking: '\(text)' (remaining in queue: \(self.queue.count))")

        // Ensure audio session is configured for speaker output before speaking
        #if os(iOS)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetooth])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            log.error("Failed to configure audio session for speech: \(error.localizedDescription)")
        }
        #endif

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = bestVoice()
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.preUtteranceDelay = 0.1
        utterance.postUtteranceDelay = 0.0

        synthesizer.speak(utterance)
        log.info("synthesizer.speak() called")
    }

    // MARK: - AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        Task { @MainActor in
            log.info("Speech started: '\(utterance.speechString)'")
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            log.info("Speech finished: '\(utterance.speechString)'")
            speakNext()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            log.info("Speech cancelled: '\(utterance.speechString)'")
        }
    }

    private func bestVoice() -> AVSpeechSynthesisVoice? {
        let enGBVoices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == "en-GB" }

        if let premium = enGBVoices.first(where: { $0.quality == .premium }) {
            return premium
        }
        if let enhanced = enGBVoices.first(where: { $0.quality == .enhanced }) {
            return enhanced
        }
        return enGBVoices.first ?? AVSpeechSynthesisVoice(language: "en-GB")
    }
}
