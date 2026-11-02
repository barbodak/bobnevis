// Renders the app icon from the SwiftUI mascot into AppIcon.appiconset.
//
//   swiftc -parse-as-library scripts/make-icon.swift App/Design/Mascot.swift -o build/make-icon && build/make-icon
//
import AppKit
import SwiftUI

struct IconView: View {
    var body: some View {
        ZStack {
            // macOS icon grid: 824pt rounded square on a 1024 canvas.
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(
                    colors: [Color(red: 1.0, green: 0.97, blue: 0.94), Color(red: 0.86, green: 0.93, blue: 0.97)],
                    startPoint: .top, endPoint: .bottom))
                .overlay(
                    // Soft snow drift at the bottom.
                    Ellipse()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 900, height: 300)
                        .offset(y: 330)
                        .blur(radius: 6)
                )
                .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 185, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.6), lineWidth: 4)
                )
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.22), radius: 18, y: 10)

            Mascot(mood: .idle)
                .frame(width: 640, height: 640)
                .offset(y: 20)
        }
        .frame(width: 1024, height: 1024)
    }
}

@main
struct MakeIcon {
    @MainActor
    static func main() throws {
        let out = URL(fileURLWithPath: "App/Resources/Assets.xcassets/AppIcon.appiconset")
        let renderer = ImageRenderer(content: IconView())
        renderer.scale = 1
        guard let cg = renderer.cgImage else { fatalError("render failed") }
        let master = NSImage(cgImage: cg, size: NSSize(width: 1024, height: 1024))

        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = size * scale
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                NSGraphicsContext.current?.imageInterpolation = .high
                master.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
                NSGraphicsContext.restoreGraphicsState()
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
            }
        }
        try master.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }?
            .write(to: URL(fileURLWithPath: "docs/icon.png"))
        print("Icon written to \(out.path)")
    }
}
