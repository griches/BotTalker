# BotTalker

A voice interface iOS app for interacting with an MCP server running the Claude Agent SDK.

## Features

- **Tap-to-talk** — tap the orb, speak, and it auto-sends when you pause
- **Always-listening mode** — passive audio monitoring that detects voice and auto-activates
- **Streaming responses** — real-time SSE streaming with status updates and progressive text display
- **Text-to-speech** — responses are spoken back using premium system voices
- **Animated orb UI** — visual feedback for idle, listening, processing, speaking, and error states

## Setup

1. Open `BotTalker.xcodeproj` in Xcode
2. Build and run on an iOS device (speech recognition requires a real device)
3. Enter your server URL and auth token in the setup screen
4. Tap "Start Talking"

## Server

This app connects to a separate HTTP server that wraps the Claude Agent SDK with MCP tools. The server exposes `POST /message/stream` with SSE responses. See [bot-talker-server](https://github.com/garyriches/bot-talker-server) for the server component.

## Requirements

- iOS 17.0+
- Xcode 16+
- A running bot-talker-server instance accessible from the device
