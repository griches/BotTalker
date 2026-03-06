import AVFoundation
import os
import SwiftUI

private let log = Logger(subsystem: "BotTalker", category: "OrbView")

struct OrbView: View {
    @Binding var isPresented: Bool
    @State private var speechRecognizer = SpeechRecognizer()
    @State private var state: OrbState = .idle
    @State private var responseText: String = ""
    @State private var statusMessage: String = ""
    @State private var permissionsGranted = false
    @State private var speechQueue = SpeechQueue()

    private let settings = AppSettings.shared
    private let client = ServerClient()

    enum OrbState: String {
        case idle
        case listening
        case processing
        case speaking
        case error
    }

    var body: some View {
        GeometryReader { geo in
            orbButton
                .position(x: geo.size.width / 2, y: geo.size.height * 0.33)

            statusText
                .frame(width: geo.size.width - 40)
                .position(x: geo.size.width / 2, y: geo.size.height * 0.52)

            VStack(spacing: 8) {
                if !statusMessage.isEmpty && state == .processing {
                    Text(statusMessage)
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .italic()
                }
                if !responseText.isEmpty {
                    ScrollView {
                        Text(responseText)
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }
                    .frame(maxHeight: geo.size.height * 0.25)
                }
            }
            .frame(width: geo.size.width - 40)
            .position(x: geo.size.width / 2, y: geo.size.height * 0.78)
        }
        .overlay(alignment: .topTrailing) {
            Button {
                stopEverything()
                isPresented = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
        .task {
            log.info("OrbView appeared, requesting permissions")
            #if os(iOS)
            do {
                try AVAudioSession.sharedInstance().setCategory(.playAndRecord, options: [.defaultToSpeaker, .allowBluetooth])
                try AVAudioSession.sharedInstance().setActive(true)
                log.info("Audio session configured for speaker output")
            } catch {
                log.error("Failed to configure audio session: \(error.localizedDescription)")
            }
            #endif
            permissionsGranted = await SpeechRecognizer.requestPermissions()
            log.info("Permissions granted: \(permissionsGranted)")
            if settings.alwaysListening && permissionsGranted {
                log.info("Always-listening enabled, starting monitoring")
                startMonitoring()
            }
        }
        .onDisappear {
            log.info("OrbView disappeared, stopping all audio")
            stopEverything()
        }
    }

    private var isAnimating: Bool {
        state == .listening || state == .speaking || speechRecognizer.isMonitoring
    }

    private func animationSpeed(outer: Bool) -> Double {
        if speechRecognizer.isMonitoring && state == .idle {
            return outer ? 2.0 : 1.5
        }
        switch state {
        case .speaking: return outer ? 1.2 : 0.9
        default: return outer ? 0.8 : 0.6
        }
    }

    private var orbButton: some View {
        Button {
            handleOrbTap()
        } label: {
            ZStack {
                Circle()
                    .fill(orbGlowColor.opacity(0.2))
                    .frame(width: 200, height: 200)
                    .scaleEffect(isAnimating ? 1.3 : 1.0)
                    .animation(isAnimating ? .easeInOut(duration: animationSpeed(outer: true)).repeatForever(autoreverses: true) : .default, value: isAnimating)

                Circle()
                    .fill(orbGlowColor.opacity(0.4))
                    .frame(width: 160, height: 160)
                    .scaleEffect(isAnimating ? 1.1 : 1.0)
                    .animation(isAnimating ? .easeInOut(duration: animationSpeed(outer: false)).repeatForever(autoreverses: true) : .default, value: isAnimating)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: orbColors,
                            center: .center,
                            startRadius: 0,
                            endRadius: 70
                        )
                    )
                    .frame(width: 140, height: 140)
                    .shadow(color: orbGlowColor.opacity(0.6), radius: state == .idle && !speechRecognizer.isMonitoring ? 10 : 30)

                Image(systemName: orbIcon)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
        .disabled(state == .processing)
    }

    private var statusText: some View {
        Group {
            switch state {
            case .idle:
                Text(!permissionsGranted ? "Microphone permission required" : speechRecognizer.isMonitoring ? "Listening for voice..." : "Tap to speak")
            case .listening:
                Text(speechRecognizer.transcript.isEmpty ? "Listening..." : speechRecognizer.transcript)
            case .processing:
                Text(statusMessage.isEmpty ? "Thinking..." : statusMessage)
            case .speaking:
                Text("Speaking...")
            case .error:
                Text(speechRecognizer.error ?? "Something went wrong")
            }
        }
        .font(.headline)
        .foregroundStyle(state == .error ? .red : .primary)
        .multilineTextAlignment(.center)
        .padding(.horizontal)
        .animation(.easeInOut, value: state)
    }

    private var orbColors: [Color] {
        if speechRecognizer.isMonitoring && state == .idle {
            return [.teal, .cyan.opacity(0.7)]
        }
        switch state {
        case .idle: return [.gray, .gray.opacity(0.6)]
        case .listening: return [.blue, .cyan]
        case .processing: return [.purple, .indigo]
        case .speaking: return [.green, .teal]
        case .error: return [.red, .orange]
        }
    }

    private var orbGlowColor: Color {
        if speechRecognizer.isMonitoring && state == .idle {
            return .teal
        }
        switch state {
        case .idle: return .gray
        case .listening: return .blue
        case .processing: return .purple
        case .speaking: return .green
        case .error: return .red
        }
    }

    private var orbIcon: String {
        if speechRecognizer.isMonitoring && state == .idle {
            return "ear"
        }
        switch state {
        case .idle: return "mic"
        case .listening: return "waveform"
        case .processing: return "ellipsis"
        case .speaking: return "speaker.wave.2"
        case .error: return "exclamationmark.triangle"
        }
    }

    private func handleOrbTap() {
        log.info("Orb tapped, current state: \(state.rawValue)")
        switch state {
        case .idle:
            guard permissionsGranted else {
                log.warning("Permissions not granted, ignoring tap")
                return
            }
            startListening()
        case .listening:
            log.info("Stopping listening via tap")
            speechRecognizer.stopListening()
        case .speaking:
            log.info("Stopping speech via tap")
            speechQueue.stopSpeaking()
            state = .idle
            if settings.alwaysListening {
                startMonitoring()
            }
        case .processing:
            log.info("Ignoring tap during processing")
        case .error:
            log.info("Resetting from error state")
            state = .idle
            if settings.alwaysListening {
                startMonitoring()
            }
        }
    }

    private func startMonitoring() {
        log.info("startMonitoring - passive voice detection")
        state = .idle
        responseText = ""
        statusMessage = ""
        speechRecognizer.startMonitoring(
            onActivated: {
                log.info("Monitoring activated - voice detected, switching to listening state")
                state = .listening
            },
            onFinished: { transcript in
                log.info("Monitoring detected speech: '\(transcript)'")
                sendMessage(transcript)
            }
        )
    }

    private func startListening() {
        log.info("startListening - setting state to listening")
        state = .listening
        responseText = ""
        statusMessage = ""
        speechRecognizer.startListening(
            onFinished: { transcript in
                log.info("Speech finished with transcript: '\(transcript)'")
                sendMessage(transcript)
            },
            onSilenceWithNoSpeech: {
                log.info("Silence with no speech detected")
                if settings.alwaysListening {
                    log.info("Always-listening: resuming monitoring")
                    startMonitoring()
                } else {
                    log.info("Not always-listening: going idle")
                    state = .idle
                }
            }
        )
    }


    private func stopEverything() {
        speechRecognizer.stopAll()
        speechQueue.stopSpeaking()
        state = .idle
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func sendMessage(_ text: String) {
        log.info("sendMessage: '\(text)'")
        state = .processing
        statusMessage = ""
        responseText = ""
        speechQueue.reset()

        Task {
            do {
                for try await event in client.streamMessage(text) {
                    switch event {
                    case .status(let message):
                        log.info("Status: \(message)")
                        statusMessage = message

                    case .text(let chunk):
                        log.info("Text chunk to speak: \(chunk)")
                        state = .speaking
                        statusMessage = ""
                        if responseText.isEmpty {
                            responseText = chunk
                        } else {
                            responseText += "\n\n" + chunk
                        }
                        speechQueue.enqueue(chunk)

                    case .result(let fullText):
                        log.info("Final result received: \(fullText)")
                        state = .speaking
                        // Only update display if result has more than what we've shown
                        if !fullText.isEmpty {
                            if responseText.isEmpty {
                                responseText = fullText
                            }
                            // Don't overwrite accumulated text - it may contain earlier messages
                        }
                        // Speak only the part we haven't spoken yet
                        let alreadySpoken = speechQueue.spokenText
                        if fullText.hasPrefix(alreadySpoken) {
                            let unsaid = String(fullText.dropFirst(alreadySpoken.count)).trimmingCharacters(in: .whitespaces)
                            if !unsaid.isEmpty {
                                log.info("Speaking remaining: \(unsaid)")
                                speechQueue.enqueue(unsaid)
                            } else {
                                log.info("Already spoke everything")
                            }
                        } else if !speechQueue.hasSpoken && !fullText.isEmpty {
                            log.info("Nothing spoken yet, speaking full result")
                            speechQueue.enqueue(fullText)
                        }

                    case .error(let message):
                        log.error("Server error event: \(message)")
                        responseText = message
                        state = .error
                        return
                    }
                }

                // Wait for all queued speech to finish
                log.info("Stream complete, waiting for speech to finish")
                await speechQueue.waitUntilDone()
                log.info("All speech done")

                state = .idle
                if settings.alwaysListening {
                    log.info("Always-listening: resuming monitoring after response")
                    startMonitoring()
                }
            } catch {
                log.error("Stream error: \(error.localizedDescription)")
                responseText = error.localizedDescription
                state = .error
            }
        }
    }
}
