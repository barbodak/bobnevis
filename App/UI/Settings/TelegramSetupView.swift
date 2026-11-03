import AppKit
import BobnevisTelegram
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Settings → Integrations: guided setup of the user's own Telegram bot.
struct TelegramSetupView: View {
    @Environment(AppModel.self) private var app
    @State private var tokenInput = ""
    @State private var checking = false
    @State private var tokenError: String?
    @State private var enabled = UserDefaults.standard.bool(forKey: TelegramController.enabledKey)

    private var tg: TelegramController { app.telegram }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                header
                step(1, String(localized: "Create your bot"), done: tg.hasToken) {
                    Text("In Telegram, open @BotFather, send /newbot, pick a name, and copy the token it gives you.")
                        .stepText()
                    Button { NSWorkspace.shared.open(URL(string: "https://t.me/BotFather")!) } label: {
                        Label("Open @BotFather", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.claySecondary)
                }
                step(2, String(localized: "Paste the token"), done: tg.hasToken) {
                    if tg.hasToken, let name = tg.botUsername {
                        HStack {
                            Label("@\(name)", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                            Spacer()
                            Button("Remove bot", role: .destructive) { tg.removeBot(); enabled = false }
                                .buttonStyle(.borderless)
                        }
                    } else {
                        HStack {
                            SecureField("123456789:ABC…", text: $tokenInput)
                                .textFieldStyle(.roundedBorder)
                                .environment(\.layoutDirection, .leftToRight)
                            Button {
                                checking = true
                                Task {
                                    tokenError = await tg.setToken(tokenInput)
                                    checking = false
                                    if tokenError == nil { tokenInput = "" }
                                }
                            } label: {
                                if checking { ProgressView().controlSize(.small) } else { Text("Connect") }
                            }
                            .disabled(tokenInput.isEmpty || checking)
                        }
                        if let tokenError {
                            Text(tokenError).font(.caption).foregroundStyle(.red)
                        }
                        Text("The token is stored in your Mac's Keychain.").stepText()
                    }
                }
                step(3, String(localized: "Pair your Telegram account"), done: !tg.pairedUsers.isEmpty) {
                    if let link = tg.pairingLink {
                        Text("Open this link (or scan it with your phone) and press Start. Only paired accounts can use your bot.")
                            .stepText()
                        HStack(alignment: .top, spacing: Theme.Spacing.l) {
                            QRCodeView(text: link.absoluteString)
                                .frame(width: 110, height: 110)
                            VStack(alignment: .leading, spacing: 8) {
                                Button { NSWorkspace.shared.open(link) } label: {
                                    Label("Open pairing link", systemImage: "link")
                                }
                                .buttonStyle(.claySecondary)
                                Text(link.absoluteString)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .environment(\.layoutDirection, .leftToRight)
                                Text("The bot must be turned on (step 4) for pairing to work.").stepText()
                            }
                        }
                    } else {
                        Text("Connect a bot first.").stepText()
                    }
                    ForEach(tg.pairedUsers) { user in
                        HStack {
                            Image(systemName: "person.crop.circle.badge.checkmark").foregroundStyle(.green)
                            Text(user.name + (user.username.map { " (@\($0))" } ?? ""))
                            Spacer()
                            Button("Remove") { tg.unpair(user) }.buttonStyle(.borderless)
                        }
                        .font(Theme.Fonts.ui(12))
                    }
                }
                step(4, String(localized: "Turn it on"), done: enabled && isRunning) {
                    Toggle("Run the bot while Bobnevis is open", isOn: $enabled)
                        .disabled(!tg.hasToken)
                        .onChange(of: enabled) { _, on in tg.setEnabled(on) }
                    statusLine
                    Text("Bobnevis keeps running in the menu bar when you close the window. Turn on “Open at login” in General so the bot is always available.")
                        .stepText()
                    if !tg.activity.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(tg.activity.prefix(5), id: \.date) { a in
                                Text("\(a.date.formatted(date: .omitted, time: .shortened))  \(a.description)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .padding(Theme.Spacing.l)
        }
    }

    private var isRunning: Bool {
        if case .running = tg.status { return true }
        return false
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "paperplane.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(Color(hex: 0x2AABEE))
            VStack(alignment: .leading, spacing: 2) {
                Text("Telegram bot").font(Theme.Fonts.display(17))
                Text("Send or forward voice notes and videos to your own bot. It replies with the text (and subtitles for videos), transcribed on this Mac.")
                    .font(Theme.Fonts.ui(12)).foregroundStyle(.secondary)
            }
        }
        .farsiAligned()
    }

    @ViewBuilder
    private var statusLine: some View {
        switch tg.status {
        case .stopped: Label("Off", systemImage: "pause.circle").foregroundStyle(.secondary)
        case .connecting: Label("Connecting…", systemImage: "antenna.radiowaves.left.and.right").foregroundStyle(.orange)
        case .running(let name):
            VStack(alignment: .leading, spacing: 6) {
                Label("Running as @\(name)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if tg.groupPrivacyOn {
                    Label("Group voice notes can't reach the bot yet. Easiest fix: make the bot an admin of the group (no rights needed). Or in @BotFather: /mybots → your bot → Bot Settings → Group Privacy → Turn off, then remove the bot from the group and add it again.",
                          systemImage: "person.3.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .error(let message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    private func step<Content: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.green : Theme.accent).frame(width: 24, height: 24)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                } else {
                    Text(Prefs.isFarsiUI ? String(n).persianDigits : String(n))
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(Theme.Fonts.ui(14, weight: .semibold))
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.m)
        .clayCard(radius: Theme.Radius.medium)
    }
}

private extension Text {
    func stepText() -> some View {
        self.font(Theme.Fonts.ui(12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// A QR code for the pairing link (scan with the phone's camera).
struct QRCodeView: View {
    let text: String

    var body: some View {
        if let image = Self.make(text) {
            Image(nsImage: image)
                .interpolation(.none)
                .resizable()
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(.white))
        }
    }

    static func make(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}
