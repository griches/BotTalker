import AVFoundation
import os
import Speech

private let log = Logger(subsystem: "BotTalker", category: "SpeechRecognizer")

@Observable
@MainActor
class SpeechRecognizer {
    var transcript: String = ""
    var isListening: Bool = false
    var isMonitoring: Bool = false
    var error: String?

    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-GB"))

    private var silenceTimer: Timer?
    private let silenceThreshold: TimeInterval = 2.0
    private var isFinishing = false

    // Audio level monitoring for always-listening mode
    private var monitorEngine: AVAudioEngine?
    private let voiceThreshold: Float = -30.0 // dB threshold to trigger recognition

    // Ring buffer to keep recent audio so we don't clip the start of speech
    private var recentBuffers: [AVAudioPCMBuffer] = []
    private let maxRecentBuffers = 15 // ~0.3s at 1024 samples / 48kHz

    private var onSpeechFinished: ((String) -> Void)?
    private var onSilenceWithNoSpeech: (() -> Void)?

    static func requestPermissions() async -> Bool {
        let speechStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                log.info("Speech authorization status: \(status.rawValue)")
                continuation.resume(returning: status == .authorized)
            }
        }

        let audioStatus: Bool
        #if os(iOS)
        if #available(iOS 17.0, *) {
            audioStatus = await AVAudioApplication.requestRecordPermission()
        } else {
            audioStatus = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
        #else
        audioStatus = true
        #endif

        log.info("Permissions - speech: \(speechStatus), audio: \(audioStatus)")
        return speechStatus && audioStatus
    }

    // MARK: - Always-listening mode: monitor audio levels, trigger recognition on voice

    private var onMonitoringActivated: (() -> Void)?

    func startMonitoring(onActivated: (() -> Void)? = nil, onFinished: @escaping (String) -> Void) {
        log.info("startMonitoring - passive audio level monitoring")

        self.onSpeechFinished = onFinished
        self.onMonitoringActivated = onActivated
        isMonitoring = true
        error = nil
        transcript = ""

        let engine = AVAudioEngine()
        self.monitorEngine = engine

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)

        recentBuffers.removeAll()

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            let level = self?.averagePower(buffer: buffer) ?? -160
            Task { @MainActor in
                guard let self, self.isMonitoring, !self.isListening else { return }

                // Keep a rolling buffer of recent audio
                self.recentBuffers.append(buffer)
                if self.recentBuffers.count > self.maxRecentBuffers {
                    self.recentBuffers.removeFirst()
                }

                if level > self.voiceThreshold {
                    log.info("Voice detected (level: \(level) dB), starting recognition with \(self.recentBuffers.count) buffered chunks")
                    let buffered = self.recentBuffers
                    let activated = self.onMonitoringActivated
                    self.stopMonitoring()
                    activated?()
                    self.startListening(
                        preBufferedAudio: buffered,
                        onFinished: onFinished,
                        onSilenceWithNoSpeech: {
                            log.info("Silence after recognition, resuming monitoring")
                            self.startMonitoring(onFinished: onFinished)
                        }
                    )
                }
            }
        }

        do {
            try engine.start()
            log.info("Audio monitoring started")
        } catch {
            log.error("Failed to start monitoring: \(error.localizedDescription)")
            self.error = "Failed to start audio monitoring"
            isMonitoring = false
        }
    }

    func stopMonitoring() {
        log.info("stopMonitoring")
        monitorEngine?.stop()
        monitorEngine?.inputNode.removeTap(onBus: 0)
        monitorEngine = nil
        isMonitoring = false
    }

    private nonisolated func averagePower(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return -160 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return -160 }

        var sum: Float = 0
        for i in 0..<frames {
            let sample = channelData[0][i]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frames))
        let db = 20 * log10(max(rms, 1e-10))
        return db
    }

    // MARK: - Active speech recognition (tap-to-talk or triggered by monitoring)

    func startListening(preBufferedAudio: [AVAudioPCMBuffer]? = nil, onFinished: @escaping (String) -> Void, onSilenceWithNoSpeech: (() -> Void)? = nil) {
        log.info("startListening called")

        guard let speechRecognizer, speechRecognizer.isAvailable else {
            log.error("Speech recognizer not available")
            error = "Speech recognition not available"
            return
        }

        self.onSpeechFinished = onFinished
        self.onSilenceWithNoSpeech = onSilenceWithNoSpeech
        self.isFinishing = false
        transcript = ""
        error = nil

        let audioEngine = AVAudioEngine()
        self.audioEngine = audioEngine

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        self.recognitionRequest = request

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            request.append(buffer)
        }

        // Replay any pre-buffered audio so we don't lose the start of speech
        if let preBufferedAudio {
            log.info("Replaying \(preBufferedAudio.count) pre-buffered audio chunks")
            for buffer in preBufferedAudio {
                request.append(buffer)
            }
        }

        recognitionTask = speechRecognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, !self.isFinishing else { return }

                if let result {
                    let text = result.bestTranscription.formattedString
                    log.info("Recognition result (isFinal: \(result.isFinal)): \(text)")
                    self.transcript = text
                    self.resetSilenceTimer()

                    if result.isFinal {
                        log.info("Got final result, finishing")
                        self.finishListening()
                    }
                }

                if let error {
                    let nsError = error as NSError
                    log.error("Recognition error: code=\(nsError.code) \(error.localizedDescription)")
                    if nsError.code != 1 && nsError.code != 1110 {
                        self.error = error.localizedDescription
                    }
                    self.finishListening()
                }
            }
        }

        do {
            try audioEngine.start()
            isListening = true
            resetSilenceTimer()
            log.info("Audio engine started, listening")
        } catch {
            log.error("Failed to start audio engine: \(error.localizedDescription)")
            self.error = "Failed to start audio engine: \(error.localizedDescription)"
            cleanup()
        }
    }

    func stopListening() {
        log.info("stopListening called (transcript: '\(self.transcript)')")
        guard !isFinishing else {
            log.info("Already finishing, ignoring stopListening")
            return
        }
        if !transcript.isEmpty {
            finishListening()
        } else {
            recognitionRequest?.endAudio()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.isFinishing else { return }
                log.info("Force finishing after stopListening timeout")
                self.finishListening()
            }
        }
    }

    func stopAll() {
        stopMonitoring()
        if isListening {
            stopListening()
        }
    }

    private func resetSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silenceThreshold, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isListening, !self.isFinishing else { return }
                log.info("Silence timer fired (transcript: '\(self.transcript)')")
                self.recognitionRequest?.endAudio()
                if self.transcript.isEmpty {
                    self.finishListening()
                }
            }
        }
    }

    private func finishListening() {
        guard !isFinishing else {
            log.info("finishListening called but already finishing, skipping")
            return
        }
        isFinishing = true
        log.info("finishListening - transcript: '\(self.transcript)'")

        silenceTimer?.invalidate()
        silenceTimer = nil
        cleanup()

        let finalTranscript = transcript
        let finishedCallback = onSpeechFinished
        let silenceCallback = onSilenceWithNoSpeech
        onSpeechFinished = nil
        onSilenceWithNoSpeech = nil

        if !finalTranscript.isEmpty {
            log.info("Calling onSpeechFinished with: '\(finalTranscript)'")
            finishedCallback?(finalTranscript)
        } else {
            log.info("No transcript, calling onSilenceWithNoSpeech")
            silenceCallback?()
        }
    }

    private func cleanup() {
        log.info("cleanup - stopping audio engine")
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isListening = false
    }
}
