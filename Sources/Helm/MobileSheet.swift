import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The `/mobile` sheet (D-33): a QR code of the Claude mobile page and one link to it.
/// SPIKE.md row 28: the binary holds no App Store or Google Play URL, so there is one link, not one per store.
struct MobileSheet: View {
    /// The `url` of the `mobile` row in Tests/HelmTests/Fixtures/spike-verdicts.json.
    static let link = URL(string: "https://claude.ai/mobile?entrypoint=claude_code_cli")!
    var workspace: WorkspaceOpening = SystemWorkspace()

    /// Modules scaled up by this factor so each stays a sharp block.
    private static let moduleScale: CGFloat = 8
    /// Light border around the code, in modules; a scanner needs it to find the code on a dark ground.
    private static let quietModules: CGFloat = 4

    /// The QR code of `text`: dark modules on a light ground with a quiet zone, scaled with nearest-neighbour. Nil for an empty string.
    static func qrImage(_ text: String) -> NSImage? {
        guard !text.isEmpty else { return nil }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(text.utf8)
        guard let code = generator.outputImage else { return nil }
        let dark = CIColor(color: NSColor(Ink.background)) ?? .black
        let light = CIColor(color: NSColor(Ink.text)) ?? .white
        let tint = CIFilter.falseColor()
        tint.inputImage = code.samplingNearest().transformed(by: CGAffineTransform(scaleX: moduleScale, y: moduleScale))
        tint.color0 = dark
        tint.color1 = light
        guard let modules = tint.outputImage else { return nil }
        let margin = quietModules * moduleScale
        let ground = CIImage(color: light).cropped(to: modules.extent.insetBy(dx: -margin, dy: -margin))
        let framed = modules.composited(over: ground)
        guard let cg = CIContext().createCGImage(framed, from: framed.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    var body: some View {
        VStack(alignment: .center, spacing: Space.md) {
            if let image = Self.qrImage(Self.link.absoluteString) {
                Image(nsImage: image).interpolation(.none).resizable()
                    .frame(width: SheetWidth.small / 2, height: SheetWidth.small / 2)
            }
            Text("Scan with your phone to get the Claude app").kitType(.meta).foregroundStyle(Ink.textSecondary)
            Button("Open Mobile Page") { workspace.open(Self.link) }.buttonStyle(.kit)
        }
        .frame(maxWidth: .infinity)
    }
}
