import Foundation
import os

private let log = Logger(subsystem: "BotTalker", category: "ServerClient")

enum ServerEvent {
    case status(String)
    case text(String)
    case result(String)
    case error(String)
}

struct ServerClient {
    let settings: AppSettings

    init(settings: AppSettings = .shared) {
        self.settings = settings
    }

    func streamMessage(_ text: String) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    guard let url = URL(string: "\(settings.serverURL)/message/stream") else {
                        throw URLError(.badURL)
                    }

                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("Bearer \(settings.authToken)", forHTTPHeaderField: "Authorization")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 120

                    let body = ["text": text]
                    request.httpBody = try JSONEncoder().encode(body)

                    log.info("Starting SSE stream to \(url.absoluteString)")

                    let (bytes, response) = try await URLSession.shared.bytes(for: request)

                    guard let httpResponse = response as? HTTPURLResponse else {
                        throw URLError(.badServerResponse)
                    }

                    guard httpResponse.statusCode == 200 else {
                        log.error("Server returned status \(httpResponse.statusCode)")
                        throw NSError(domain: "BotTalker", code: httpResponse.statusCode, userInfo: [NSLocalizedDescriptionKey: "Server error: \(httpResponse.statusCode)"])
                    }

                    var currentEvent: String?
                    var currentData: String?

                    // Note: URLSession.bytes.lines skips empty lines,
                    // so we can't rely on blank-line delimiters for SSE.
                    // Instead, dispatch the pending event whenever a new
                    // event: line arrives or the stream ends.
                    for try await line in bytes.lines {
                        log.info("SSE line: \(line)")

                        if line.hasPrefix("event: ") {
                            // A new event starting — flush any pending event
                            if let event = currentEvent, let data = currentData {
                                if let serverEvent = parseEvent(type: event, data: data) {
                                    continuation.yield(serverEvent)
                                }
                            }
                            currentEvent = String(line.dropFirst(7))
                            currentData = nil
                        } else if line.hasPrefix("data: ") {
                            currentData = String(line.dropFirst(6))
                        }
                    }

                    // Handle final event when stream ends
                    if let event = currentEvent, let data = currentData {
                        if let serverEvent = parseEvent(type: event, data: data) {
                            continuation.yield(serverEvent)
                        }
                    }

                    log.info("SSE stream ended")
                    continuation.finish()
                } catch {
                    log.error("SSE stream error: \(error.localizedDescription)")
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    private func parseEvent(type: String, data: String) -> ServerEvent? {
        guard let jsonData = data.data(using: .utf8) else {
            log.error("Failed to convert event data to UTF-8")
            return nil
        }

        do {
            let json = try JSONDecoder().decode([String: String].self, from: jsonData)

            switch type {
            case "status":
                if let text = json["text"] {
                    log.info("Event status: \(text)")
                    return .status(text)
                }
            case "text", "assistant":
                if let text = json["text"] {
                    log.info("Event text: \(text)")
                    return .text(text)
                }
            case "result", "result/success":
                if let text = json["text"] {
                    log.info("Event result: \(text)")
                    return .result(text)
                }
            case "error", "result/error":
                if let error = json["error"] ?? json["text"] {
                    log.error("Event error: \(error)")
                    return .error(error)
                }
            case "rate_limit_event", "system/init":
                log.info("Ignoring event type: \(type)")
            default:
                log.warning("Unknown event type: \(type)")
            }
        } catch {
            log.error("Failed to parse event JSON: \(error.localizedDescription)")
        }

        return nil
    }
}
