# Bobnevis integrations

Integrations are optional modules that use Bobnevis' on-device transcription from
outside the main window. Nothing is implemented yet; this folder defines the contract.

## The contract

- `TranscriptionService`: what the app gives your module.
  - `transcribe(fileAt:language:)` decodes any supported file, including Telegram/WhatsApp
    `.ogg` Opus voice notes, and runs the user's selected model. It returns a
    cleaned-up `IntegrationTranscript`.
  - `save(_:from:)` stores the text (never the audio) in the integration's feed in the app, grouped by chat.
- `IntegrationModule`: what your module implements (`start(service:)`, `stop()`, display info).
- `IntegrationRegistry.available`: where modules are registered so they show up in Settings.

## Sketch: a local Telegram bot transcriber

The idea is to forward a voice note to your own bot (or let it read your account) and get the Farsi text back,
all transcribed locally on your Mac.

1. Create `Sources/BobnevisTelegram/TelegramBotModule.swift` as a new target that depends on
   `BobnevisIntegrations`.
2. Bot API route (simplest): long-poll `getUpdates` with a bot token stored in the Keychain.
   For each `message.voice` / `message.audio`, download it with `getFile` into a temp file,
   call `service.transcribe(fileAt:language: .persian)`, reply with `sendMessage`
   (split at 4096 characters), and delete the temp file.
3. User-account route (reads your own chats): use TDLib (`tdjson`) instead of the Bot API.
   It's heavier, but it can transcribe voice notes in any chat.
4. Optionally call `service.save(_:from:)` so the text shows up in the app's Telegram feed.
5. Register `TelegramBotModule.self` in `IntegrationRegistry.available`.

Keep secrets (bot tokens, TDLib keys) in the Keychain, never in UserDefaults or the repo.
