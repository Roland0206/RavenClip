import AppKit
import ImageIO
import RavenVoiceCore
import SwiftUI
import UniformTypeIdentifiers

private let sample = "Draft the spring garden plan before Friday."
private let renderScale = 1
private let firstSectionTop: CGFloat = 88
private let sectionStride: CGFloat = 334

private struct AppearanceCase {
    let theme: MaccyTheme
    let scheme: ColorScheme
    var increased = false
    var showNative = false

    var ravenID: String {
        switch theme {
        case .brownPlum: "brown-plum"
        case .ghostTypeCharcoal: "ghost-type-charcoal"
        default: theme.rawValue
        }
    }

    var isAdaptive: Bool { ReviewWindowThemeRegistry.adaptiveThemeIDs.contains(ravenID) }

    var ravenTheme: RavenMacTheme {
        RavenMacTheme(themeID: ravenID, preference: .system, systemIsDark: scheme == .dark, increasedContrast: increased)
    }

    var maccyPalette: RavenAppearancePalette {
        RavenAppearancePalette(theme: theme, colorScheme: scheme, contrast: increased ? .increased : .standard)
    }

    var systemLabel: String {
        let system = scheme == .dark ? "Dark system" : "Light system"
        return increased ? system + " · Increased Contrast" : system
    }

    func appearance(dark: Bool, increased: Bool) -> NSAppearance {
        let name: NSAppearance.Name = switch (dark, increased) {
        case (false, false): .aqua
        case (true, false): .darkAqua
        case (false, true): .accessibilityHighContrastAqua
        case (true, true): .accessibilityHighContrastDarkAqua
        }
        return NSAppearance(named: name)!
    }
}

private let cases = [
    AppearanceCase(theme: .raven, scheme: .light, showNative: true),
    AppearanceCase(theme: .raven, scheme: .dark, showNative: true),
    AppearanceCase(theme: .raven, scheme: .light, increased: true),
    AppearanceCase(theme: .raven, scheme: .dark, increased: true),
    AppearanceCase(theme: .fjord, scheme: .dark),
    AppearanceCase(theme: .paper, scheme: .light),
    AppearanceCase(theme: .brownPlum, scheme: .light),
    AppearanceCase(theme: .ghostTypeCharcoal, scheme: .light),
]

// Model-free reconstruction of the passive success content and visible hover controls.
// StatusSurface is the production view; the controller and OverlayActions window are not used.
@MainActor private func resultView(theme: ReviewWindowTheme) -> StatusSurface {
    let panel = StatusSurface(frame: NSRect(x: 0, y: 0, width: 360, height: 76))
    let usesGlass = panel.apply(theme: theme, compact: false, reduceTransparency: false)
    precondition(!usesGlass, "Normal result must be opaque")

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
    let body = panel.body
    body.addSubview(row)
    NSLayoutConstraint.activate([
        row.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 12),
        row.centerYAnchor.constraint(equalTo: body.centerYAnchor),
        row.trailingAnchor.constraint(lessThanOrEqualTo: body.trailingAnchor, constant: -32),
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
        body.addSubview(button)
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

// Genuine SearchFieldView; model-free popup and history rows. Native uses a solid
// stand-in because app-window materials cannot be evaluated against an offscreen canvas.
private struct MaccyFixture: View {
    let palette: RavenAppearancePalette?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Popup.cornerRadius + Popup.horizontalPadding, style: .continuous)
        VStack(spacing: 4) {
            SearchFieldView(placeholder: "Search", query: .constant("spring"), isSearchFocused: true)
                .frame(height: 23)
            row(sample, key: "⌘1", selected: true)
            row("Spring seed inventory", key: "⌘2")
            row("Spring workshop dates", key: "⌘3")
        }
        .padding(Popup.horizontalPadding)
        .frame(width: 380)
        .background(palette?.surface ?? Color(nsColor: .windowBackgroundColor), in: shape)
        .overlay {
            if let palette {
                shape.strokeBorder(palette.frameEdge, lineWidth: palette.outlineWidth)
            }
        }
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
        .foregroundStyle(palette?.text ?? (selected ? .white : .primary))
        .background(selected ? (palette?.selection ?? Color.accentColor.opacity(0.8)) : .white.opacity(0.001))
        .overlay(alignment: .leading) {
            if selected, let palette, palette.selectionRailWidth > 0 {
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

@MainActor private func maccyImage(palette: RavenAppearancePalette?, dark: Bool, appearance: NSAppearance) -> CGImage {
    let host = NSHostingView(rootView: MaccyFixture(palette: palette).environment(\.colorScheme, dark ? .dark : .light))
    host.appearance = appearance
    host.frame.size = host.fittingSize
    return snapshot(host)
}

@MainActor private struct Sheet {
    let context: CGContext
    static let width = 832
    static let height = Int(firstSectionTop + CGFloat(cases.count) * sectionStride) + 10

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

private func audit(_ mode: AppearanceCase, theme: ReviewWindowTheme, palette: RavenAppearancePalette) {
    let selected = contrast(palette.text, palette.selection)
    let fieldText = contrast(palette.text, palette.field)
    let fieldMuted = contrast(palette.mutedText, palette.field)
    let focus = contrast(palette.searchOutlineColor(isFocused: true), palette.field)
    let rail = contrast(palette.accent, palette.selection)
    precondition(min(selected, fieldText, fieldMuted) >= 4.5 && focus >= 3,
                 "Maccy text or focus contrast regression: \(theme.name) / \(mode.systemLabel)")
    precondition(mode.increased ? palette.selectionRailWidth > 0 && rail >= 3 : palette.selectionRailWidth == 0,
                 "Maccy selection rail regression: \(theme.name) / \(mode.systemLabel)")

    let panel = Color(hex: theme.panelBackground)
    let resultTitle = contrast(Color(hex: theme.titleText), panel)
    let resultHint = contrast(Color(hex: theme.hintText), panel)
    let editorText = contrast(Color(hex: theme.bodyText), panel)
    let railLabel = mode.increased ? String(format: "%.2f", rail) : "—"
    print("\(theme.name) / \(mode.systemLabel)" + String(format: " | %.2f / %.2f / %.2f / %.2f / %@ | %.2f / %.2f / %.2f",
                          selected, fieldText, fieldMuted, focus, railLabel, resultTitle, resultHint, editorText))
}

@main struct RenderComparison {
    @MainActor static func main() throws {
        _ = NSApplication.shared // Initialize AppKit fonts and controls; no window is created or shown.
        guard CommandLine.arguments.count == 2 else { fatalError("Usage: render-comparison OUTPUT") }
        let sheet = Sheet()
        sheet.fill(0, 0, CGFloat(Sheet.width), CGFloat(Sheet.height), color: NSColor(hex: "#edf1f5"))
        sheet.text("Appearance comparison", 26, 18, size: 28, weight: .bold)
        sheet.text("RavenVoice and Maccy  /  Offscreen design render · Synthetic text · No live UI", 26, 55, size: 13)
        print("Preset / system | Maccy selected text / search text / search muted text / focus outline / rail | RavenVoice result title / result hint / editor text")
        for (index, mode) in cases.enumerated() {
            let start = firstSectionTop + CGFloat(index) * sectionStride
            let macTheme = mode.ravenTheme
            let theme = macTheme.colors.base
            let expectedID = mode.isAdaptive && mode.scheme == .light ? mode.ravenID + "-light" : mode.ravenID
            guard let resource = Bundle.main.url(forResource: expectedID, withExtension: "json"),
                  try JSONDecoder().decode(ReviewWindowTheme.self, from: Data(contentsOf: resource)) == theme else {
                fatalError("Production RavenVoice resolver didn't load \(expectedID).json")
            }
            let palette = mode.maccyPalette
            audit(mode, theme: theme, palette: palette)
            let dark = macTheme.isDark
            sheet.fill(16, start, 800, sectionStride - 8, color: .white)
            sheet.fill(22, start + 35, 788, sectionStride - 49, color: NSColor(hex: dark ? "#20252d" : "#e7ebf0"))
            sheet.text(theme.name, 28, start + 7, size: 17, weight: .bold)
            sheet.text(mode.systemLabel + (mode.isAdaptive ? "" : " · Fixed dark preset"), 426, start + 10, size: 12, weight: .semibold)
            let noteColor = dark ? "#d6dfe8" : "#3e4c5c"
            sheet.text("RavenVoice · Result + editor", 30, start + 42, size: 12, weight: .semibold, color: noteColor)
            sheet.text("Maccy · Search + selected row", 426, start + 42, size: 12, weight: .semibold, color: noteColor)
            let ravenAppearance = macTheme.windowAppearance ?? mode.appearance(dark: dark, increased: mode.increased)
            ravenAppearance.performAsCurrentDrawingAppearance {
                let result = resultView(theme: theme)
                result.appearance = ravenAppearance
                sheet.image(snapshot(result), 30, start + 61)
                let editor = OverlayTranscriptEditor(text: sample, theme: macTheme, save: { _ in }, cancel: {})
                editor.appearance = ravenAppearance
                sheet.image(snapshot(editor), 30, start + 145)
            }
            let maccyAppearance = mode.appearance(dark: dark, increased: mode.increased)
            maccyAppearance.performAsCurrentDrawingAppearance {
                sheet.image(maccyImage(palette: palette, dark: dark, appearance: maccyAppearance), 426, start + 61)
                if mode.showNative {
                    sheet.text("Maccy · Native controls (solid backdrop)", 426, start + 185, size: 12, weight: .semibold, color: noteColor)
                    sheet.image(maccyImage(palette: nil, dark: dark, appearance: maccyAppearance), 426, start + 202)
                }
            }
            if !mode.showNative {
                let focus = Double(palette.searchOutlineWidth(isFocused: true)).formatted(.number.locale(Locale(identifier: "en_US")))
                let rail = Int(palette.selectionRailWidth)
                sheet.text("Focus: \(focus) pt  ·  Selection rail: \(rail == 0 ? "none" : "\(rail) pt")",
                           426, start + 185, size: 12, color: noteColor)
            }
        }
        try sheet.save(sheet.context.makeImage()!, to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
