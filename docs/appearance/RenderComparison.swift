import AppKit
import ImageIO
import RavenVoiceCore
import SwiftUI
import UniformTypeIdentifiers

private let sample = "Draft the spring garden plan before Friday."
private let renderScale = 2
private let firstSectionTop: CGFloat = 102
private let sectionStride: CGFloat = 332
private let editorOffset: CGFloat = 137

private struct AppearanceCase {
    let label: String
    let scheme: ColorScheme
    let increased: Bool

    var ravenTheme: RavenMacTheme {
        RavenMacTheme(themeID: "raven", preference: .system, systemIsDark: scheme == .dark, increasedContrast: increased)
    }

    var maccyPalette: RavenAppearancePalette {
        RavenAppearancePalette(colorScheme: scheme, contrast: increased ? .increased : .standard)
    }

    var appKit: NSAppearance {
        let name: NSAppearance.Name = switch (scheme, increased) {
        case (.light, false): .aqua
        case (.dark, false): .darkAqua
        case (.light, true): .accessibilityHighContrastAqua
        case (.dark, true): .accessibilityHighContrastDarkAqua
        @unknown default: fatalError("Unknown color scheme")
        }
        return NSAppearance(named: name)!
    }
}

private let cases = [
    AppearanceCase(label: "Light", scheme: .light, increased: false),
    AppearanceCase(label: "Dark", scheme: .dark, increased: false),
    AppearanceCase(label: "Light · Increased Contrast", scheme: .light, increased: true),
    AppearanceCase(label: "Dark · Increased Contrast", scheme: .dark, increased: true),
]

// Standalone design reconstruction of TransientStatusOverlayController's passive success view.
// Calling the controller or OverlayActions.place would order real windows on screen.
@MainActor private func resultView(theme: ReviewWindowTheme) -> NSView {
    let panel = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 76))
    panel.wantsLayer = true
    panel.layer?.cornerRadius = 14
    panel.layer?.borderWidth = 1
    panel.layer?.backgroundColor = NSColor(hex: theme.panelBackground, alpha: 0.97).cgColor
    panel.layer?.borderColor = NSColor(hex: theme.panelBorder, alpha: 0.98).cgColor

    let icon = NSTextField(labelWithString: "✓")
    icon.font = .systemFont(ofSize: 20, weight: .semibold)
    icon.textColor = .systemGreen
    let title = NSTextField(labelWithString: "Copied to clipboard")
    title.font = .systemFont(ofSize: 13.5, weight: .semibold)
    title.textColor = NSColor(hex: theme.titleText)
    let subtitle = NSTextField(labelWithString: sample)
    subtitle.font = .systemFont(ofSize: 10.5)
    subtitle.maximumNumberOfLines = 2
    subtitle.lineBreakMode = .byWordWrapping
    subtitle.textColor = NSColor(hex: theme.hintText)
    let text = NSStackView(views: [title, subtitle])
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 4
    let row = NSStackView(views: [icon, text])
    row.orientation = .horizontal
    row.alignment = .centerY
    row.spacing = 12
    row.translatesAutoresizingMaskIntoConstraints = false
    panel.addSubview(row)
    NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
        row.centerYAnchor.constraint(equalTo: panel.centerYAnchor),
        row.trailingAnchor.constraint(lessThanOrEqualTo: panel.trailingAnchor, constant: -32),
    ])

    for (index, symbol) in ["arrow.up.and.down.and.arrow.left.and.right", "pencil", "xmark"].enumerated() {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) else {
            fatalError("Missing SF Symbol: \(symbol)")
        }
        let button = NSButton(image: image, target: nil, action: nil)
        button.frame = NSRect(x: 282 + index * 24, y: 47, width: 22, height: 22)
        button.isBordered = false
        button.contentTintColor = NSColor(hex: theme.secondaryButtonText)
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.layer?.borderWidth = 1
        button.layer?.backgroundColor = NSColor(hex: theme.secondaryButtonBackground).cgColor
        button.layer?.borderColor = NSColor(hex: theme.secondaryButtonBorder).cgColor
        panel.addSubview(button)
    }
    return panel
}

@MainActor private func snapshot(_ view: NSView) -> CGImage {
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    let bounds = view.bounds
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * renderScale,
        pixelsHigh: Int(bounds.height) * renderScale, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    bitmap.size = bounds.size
    view.cacheDisplay(in: bounds, to: bitmap)
    return bitmap.cgImage!
}

// Synthetic popup fragment: genuine SearchFieldView, model-free history rows.
private struct MaccyFixture: View {
    let palette: RavenAppearancePalette

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Popup.cornerRadius + Popup.horizontalPadding, style: .continuous)
        VStack(spacing: 4) {
            SearchFieldView(placeholder: "Search", query: .constant("spring"), isSearchFocused: true)
                .frame(height: 23)
            row(sample, key: "⌘1", selected: true)
            row("Spring seed inventory", key: "⌘2")
            row("Spring workshop dates", key: "⌘3")
        }
        .padding(5)
        .frame(width: 380)
        .background(palette.surface, in: shape)
        .overlay { shape.strokeBorder(palette.edge, lineWidth: palette.outlineWidth) }
        .environment(\.ravenAppearancePalette, palette)
        .environment(AppState())
    }

    private func row(_ title: String, key: String, selected: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(title)
            Spacer()
            Text(key).font(.system(size: 11))
        }
        .padding(.horizontal, 10)
        .frame(minHeight: Popup.itemHeight)
        .foregroundStyle(selected ? palette.text : .primary)
        .background(selected ? palette.selection : .white.opacity(0.001))
        .overlay(alignment: .leading) {
            if selected {
                Capsule()
                    .fill(palette.accent)
                    .frame(width: palette.selectionRailWidth)
                    .padding(.leading, 1)
                    .padding(.vertical, 4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Popup.cornerRadius, style: .continuous))
    }
}

@MainActor private struct Sheet {
    let context: CGContext
    static let width = 892
    static let height = 1460

    init() {
        context = CGContext(
            data: nil, width: Self.width * renderScale, height: Self.height * renderScale,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.scaleBy(x: CGFloat(renderScale), y: CGFloat(renderScale))
    }

    func rect(_ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: x, y: CGFloat(Self.height) - top - height, width: width, height: height)
    }

    func fill(_ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat, color: NSColor) {
        context.setFillColor(color.cgColor)
        context.fill(rect(x, top, width, height))
    }

    func text(_ string: String, _ x: CGFloat, _ top: CGFloat, size: CGFloat,
              weight: NSFont.Weight = .regular, color: String = "#172332") {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let text = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor(hex: color),
        ])
        text.draw(at: rect(x, top, 0, text.size().height).origin)
        NSGraphicsContext.restoreGraphicsState()
    }

    func image(_ image: CGImage, _ x: CGFloat, _ top: CGFloat) {
        context.draw(image, in: rect(x, top, CGFloat(image.width / renderScale), CGFloat(image.height / renderScale)))
    }

    func save(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
}

private func luminance(_ color: Color) -> Double {
    let rgb = color.resolve(in: EnvironmentValues())
    return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
}

private func contrast(_ first: Color, _ second: Color) -> Double {
    let a = luminance(first)
    let b = luminance(second)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
}

private func sampleSRGB(_ image: CGImage, x: Int, y: Int) -> Color {
    let crop = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!
    var pixel = [UInt8](repeating: 0, count: 4)
    pixel.withUnsafeMutableBytes { bytes in
        let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return Color(.sRGB, red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
}

@MainActor private func audit(_ image: CGImage) {
    print("Appearance | Maccy selected text / focus outline / popup outline / rail | RavenVoice result title / result hint / editor text / rendered editor header (estimate)")
    for (index, mode) in cases.enumerated() {
        let palette = mode.maccyPalette
        let theme = mode.ravenTheme.colors.base
        if !mode.increased {
            let roles = [("surface", palette.surface, theme.windowBackground), ("field", palette.field, theme.fieldBackground),
                         ("edge", palette.edge, theme.windowBorder), ("text", palette.text, theme.bodyText),
                         ("accent", palette.accent, theme.accent), ("selection", palette.selection, theme.selectionBackground)]
            for (name, color, hex) in roles {
                let a = color.resolve(in: EnvironmentValues()), b = Color(hex: hex).resolve(in: EnvironmentValues())
                precondition(max(abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue), abs(a.opacity - b.opacity)) < 0.001,
                             "Shared Raven role drift: \(mode.label) \(name) should match \(hex)")
            }
        }
        // OverlayTranscriptEditor draws text directly on the same opaque panel surface as its title.
        let editorText = contrast(Color(hex: theme.bodyText), Color(hex: theme.panelBackground))
        let resultTitle = contrast(Color(hex: theme.titleText), Color(hex: theme.panelBackground))
        let resultHint = contrast(Color(hex: theme.hintText), Color(hex: theme.panelBackground))
        let selected = contrast(palette.text, palette.selection)
        let focus = contrast(palette.accent, palette.field)
        let edge = contrast(palette.edge, palette.surface)
        let rail = contrast(palette.accent, palette.selection)
        precondition(selected >= 4.5 && min(focus, edge, rail) >= 3, "Maccy palette contrast regression: \(mode.label)")
        // Sample an empty part of the editor title band on the composited sheet.
        let headerY = firstSectionTop + CGFloat(index) * sectionStride + editorOffset + 13
        let header = sampleSRGB(image, x: 250 * renderScale, y: Int(headerY) * renderScale)
        let title = contrast(Color(hex: theme.titleText), header)
        print(mode.label + String(format: " | %.2f / %.2f / %.2f / %.2f | %.2f / %.2f / %.2f / %.2f",
                                  selected, focus, edge, rail, resultTitle, resultHint, editorText, title))
    }
}

@main struct RenderComparison {
    @MainActor static func main() throws {
        _ = NSApplication.shared // Initialize AppKit fonts and controls; no window is created or shown.
        guard CommandLine.arguments.count == 2 else { fatalError("Usage: render-comparison OUTPUT") }
        let sheet = Sheet()
        sheet.fill(0, 0, CGFloat(Sheet.width), CGFloat(Sheet.height), color: NSColor(hex: "#edf1f5"))
        sheet.text("Appearance comparison", 36, 24, size: 31, weight: .bold)
        sheet.text("RavenVoice and Maccy  /  Offscreen design render · Synthetic text · No live UI", 36, 67, size: 13)
        for (index, mode) in cases.enumerated() {
            let start = firstSectionTop + CGFloat(index) * sectionStride
            let light = mode.scheme == .light
            sheet.fill(24, start, 844, 318, color: .white)
            sheet.fill(34, start + 51, 824, 257, color: NSColor(hex: light ? "#e7ebf0" : "#20252d"))
            sheet.text(mode.label, 42, start + 7, size: 17, weight: .bold)
            sheet.text("RavenVoice · Result + editor", 46, start + 31, size: 12, weight: .semibold)
            sheet.text("Maccy · Search + selected row", 466, start + 31, size: 12, weight: .semibold)
            let palette = mode.maccyPalette
            let macTheme = mode.ravenTheme
            precondition(macTheme.colors.base.id == (light ? "raven-light" : "raven"), "RavenVoice theme asset did not load")
            mode.appKit.performAsCurrentDrawingAppearance {
                let result = resultView(theme: macTheme.colors.base)
                result.appearance = mode.appKit
                sheet.image(snapshot(result), 46, start + 59)
                let editor = OverlayTranscriptEditor(text: sample, theme: macTheme, save: { _ in }, cancel: {})
                editor.appearance = mode.appKit
                sheet.image(snapshot(editor), 46, start + editorOffset)
                let host = NSHostingView(rootView: MaccyFixture(palette: palette).environment(\.colorScheme, mode.scheme))
                host.appearance = mode.appKit
                host.frame.size = host.fittingSize
                sheet.image(snapshot(host), 466, start + 59)
            }
            let focusWidth = Int(palette.searchOutlineWidth(isFocused: true))
            let railWidth = Int(palette.selectionRailWidth)
            let noteColor = light ? "#3e4c5c" : "#d6dfe8"
            sheet.text("Focused outline: \(focusWidth) pt  ·  Selection rail: \(railWidth) pt",
                       467, start + 185, size: 12, color: noteColor)
        }
        sheet.text("RavenVoice: Raven (System)  /  Maccy: Raven appearance (opt-in)", 36, 1430, size: 12)
        let image = sheet.context.makeImage()!
        audit(image)
        try sheet.save(image, to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
