import AppKit
import SwiftUI

/// Settings → AI tools: use Bobnevis as a local speech-to-text tool from AI agents
/// (MCP) or the terminal, so audio never has to be sent to a cloud model.
struct AIToolsSettings: View {
    @State private var installMessage: String?
    @AppStorage(Prefs.Key.titlePrompt) private var titlePrompt = ""

    private var macOSDir: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS") }
    private var mcpPath: String { macOSDir.appendingPathComponent("bobnevis-mcp").path }
    private var cliPath: String { macOSDir.appendingPathComponent("bobnevis-cli").path }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Local speech-to-text for AI assistants")
                        .font(Theme.Fonts.display(17))
                    Text("Let Claude, Cursor or any MCP-compatible assistant transcribe audio and video files on this Mac. The assistant only sends a file path and receives text, so it uses far fewer tokens and your audio never leaves the computer.")
                        .font(Theme.Fonts.ui(12))
                        .foregroundStyle(.secondary)
                }
                .farsiAligned()

                SetupBlock(title: "Claude Code", command: "claude mcp add bobnevis -- \"\(mcpPath)\"")
                SetupBlock(title: "Claude Desktop / Cursor (JSON)", command: """
                {
                  "mcpServers": {
                    "bobnevis": { "command": "\(mcpPath)" }
                  }
                }
                """)
                SetupBlock(title: String(localized: "Terminal"), command: "\"\(cliPath)\" transcribe ~/Downloads/voice.ogg --format srt")

                HStack {
                    Button("Install “bobnevis” command") { installCLI() }
                    if let installMessage {
                        Text(installMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Tools: transcribe(path, language, format: text | srt | vtt | segments) and list_models. They use the model selected in Bobnevis.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .farsiAligned()

                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Auto-title instructions").font(Theme.Fonts.ui(13, weight: .semibold))
                        Spacer()
                        Text(AutoTitler.isAvailable ? String(localized: "Apple Intelligence: on") : String(localized: "Apple Intelligence: unavailable"))
                            .font(.caption).foregroundStyle(AutoTitler.isAvailable ? .green : .secondary)
                    }
                    Text("Projects get a new title every 50 words from Apple's on-device model, until you rename them yourself. These are the instructions it receives.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: Binding(
                        get: { titlePrompt.isEmpty ? AutoTitler.defaultTitlePrompt : titlePrompt },
                        set: { titlePrompt = $0 }))
                        .font(.system(size: 12, design: .monospaced))
                        .frame(height: 90)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.selection.opacity(0.5)))
                        .environment(\.layoutDirection, .leftToRight)
                    Button("Reset to default") { titlePrompt = "" }
                        .buttonStyle(.borderless)
                }
            }
            .padding(Theme.Spacing.l)
        }
    }

    /// Symlinks ~/.local/bin/bobnevis → the CLI inside the app (no admin rights needed).
    private func installCLI() {
        let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
        let link = bin.appendingPathComponent("bobnevis")
        do {
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: link)
            try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: cliPath)
            installMessage = String(localized: "Installed to ~/.local/bin/bobnevis")
        } catch {
            installMessage = error.localizedDescription
        }
    }
}

private struct SetupBlock: View {
    let title: String
    let command: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(Theme.Fonts.ui(12, weight: .semibold))
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    Label(copied ? String(localized: "Copied") : String(localized: "Copy"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderless)
            }
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.selection.opacity(0.5)))
                .environment(\.layoutDirection, .leftToRight)
        }
    }
}
