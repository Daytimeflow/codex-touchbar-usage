#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agentbar-readme-demo.XXXXXX")"
OUTPUT="${PLUGIN_DIR}/assets/demo.gif"

cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT

command -v swiftc >/dev/null
command -v ffmpeg >/dev/null

STRIPS_DIR="${WORK_DIR}/strips"
SCALED_DIR="${WORK_DIR}/scaled"
FRAMES_DIR="${WORK_DIR}/frames"
mkdir -p "${STRIPS_DIR}" "${SCALED_DIR}" "${FRAMES_DIR}"

echo "[1/4] Rendering native @2x AppKit Touch Bar strips..."
TOUCHBAR_PREVIEW_DIR="${STRIPS_DIR}" bash "${SCRIPT_DIR}/test_touchbar_ui.sh" >/dev/null

echo "[2/4] Downscaling strips with Lanczos to 768x32..."
for name in \
  01-codex.png \
  09-antigravity.png \
  13-agy-3p.png \
  11-dsh-gpt.png \
  12-dsh-api.png \
  14-claude-glm.png \
  08-detail-expanded.png
do
  ffmpeg -y -loglevel error \
    -i "${STRIPS_DIR}/${name}" \
    -vf "scale=768:32:flags=lanczos" \
    "${SCALED_DIR}/${name}"
done

echo "[3/4] Compositing bright MacBook Pro hardware frames..."
cat > "${WORK_DIR}/compose.swift" <<'SWIFT'
import AppKit
import CoreGraphics
import Foundation

struct RGB {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat
    var nsColor: NSColor { NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: 1.0) }
    func alpha(_ a: CGFloat) -> NSColor {
        NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
    }
}

struct SceneSpec {
    let index: Int
    let title: String
    let subtitle: String
    let badge: String
    let accent: RGB
    let ink: RGB
    let stripFile: String? // nil => native macOS Control Strip
    let activeTab: Int
    let tabTag: String?
}

let scenes: [SceneSpec] = [
    SceneSpec(
        index: 0,
        title: "Codex",
        subtitle: "Official Quota & Reset Cards",
        badge: "CODEX OFFICIAL",
        accent: RGB(r: 76, g: 168, b: 28),
        ink: RGB(r: 43, g: 112, b: 14),
        stripFile: "01-codex.png",
        activeTab: 0,
        tabTag: nil
    ),
    SceneSpec(
        index: 1,
        title: "Antigravity",
        subtitle: "Gemini 5h / 1W Quota Pool",
        badge: "AGY · GEMINI",
        accent: RGB(r: 59, g: 108, b: 240),
        ink: RGB(r: 36, g: 76, b: 194),
        stripFile: "09-antigravity.png",
        activeTab: 1,
        tabTag: "Gem"
    ),
    SceneSpec(
        index: 2,
        title: "Antigravity → Switch to Claude",
        subtitle: "Auto-Routes to 3P Pool",
        badge: "AGY → 3P POOL",
        accent: RGB(r: 124, g: 58, b: 237),
        ink: RGB(r: 97, g: 38, b: 196),
        stripFile: "13-agy-3p.png",
        activeTab: 1,
        tabTag: "3P"
    ),
    SceneSpec(
        index: 3,
        title: "DeepSeek Harness (DSH)",
        subtitle: "Switch to GPT → Codex Pool",
        badge: "DSH → CODEX",
        accent: RGB(r: 16, g: 163, b: 127),
        ink: RGB(r: 10, g: 120, b: 92),
        stripFile: "11-dsh-gpt.png",
        activeTab: 2,
        tabTag: "GPT"
    ),
    SceneSpec(
        index: 4,
        title: "DeepSeek Harness (DSH)",
        subtitle: "Switch to DeepSeek API → Balance Mode",
        badge: "DSH · API MODE",
        accent: RGB(r: 14, g: 132, b: 204),
        ink: RGB(r: 8, g: 98, b: 158),
        stripFile: "12-dsh-api.png",
        activeTab: 2,
        tabTag: "API"
    ),
    SceneSpec(
        index: 5,
        title: "Claude Code",
        subtitle: "Custom Endpoint → GLM Pool",
        badge: "CLAUDE → GLM",
        accent: RGB(r: 13, g: 148, b: 136),
        ink: RGB(r: 12, g: 112, b: 103),
        stripFile: "14-claude-glm.png",
        activeTab: 3,
        tabTag: "GLM"
    ),
    SceneSpec(
        index: 6,
        title: "Tap Any Panel",
        subtitle: "5-Column Detail View",
        badge: "TAP · 5-COL DETAIL",
        accent: RGB(r: 16, g: 163, b: 127),
        ink: RGB(r: 10, g: 120, b: 92),
        stripFile: "08-detail-expanded.png",
        activeTab: 4,
        tabTag: nil
    ),
    SceneSpec(
        index: 7,
        title: "Switch to Other App",
        subtitle: "Restores macOS Control Strip",
        badge: "CONTROL STRIP",
        accent: RGB(r: 100, g: 116, b: 139),
        ink: RGB(r: 71, g: 85, b: 105),
        stripFile: nil,
        activeTab: 5,
        tabTag: nil
    ),
]

let tabLabels = ["Codex", "Antigravity", "DSH", "Claude", "Tap Detail", "Other App"]

let W = 960
let H = 240
let scaledDir = CommandLine.arguments[1]
let outDir = CommandLine.arguments[2]

func drawRoundedRect(_ rect: NSRect, radius: CGFloat, fill: NSColor? = nil, stroke: NSColor? = nil, lineWidth: CGFloat = 1.0) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    if let fill = fill {
        fill.setFill()
        path.fill()
    }
    if let stroke = stroke {
        stroke.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }
}

func drawText(_ text: String, at point: NSPoint, font: NSFont, color: NSColor) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
    ]
    (text as NSString).draw(at: point, withAttributes: attrs)
}

func measureText(_ text: String, font: NSFont) -> NSSize {
    (text as NSString).size(withAttributes: [.font: font])
}

func drawSFSymbol(_ name: String, in rect: NSRect, color: NSColor, pointSize: CGFloat, weight: NSFont.Weight = .medium) {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
        return
    }
    let tinted = NSImage(size: base.size)
    tinted.lockFocus()
    color.set()
    let imgRect = NSRect(origin: .zero, size: base.size)
    base.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    imgRect.fill(using: .sourceAtop)
    tinted.unlockFocus()

    let drawSize = base.size
    let dest = NSRect(
        x: rect.midX - drawSize.width / 2.0,
        y: rect.midY - drawSize.height / 2.0,
        width: drawSize.width,
        height: drawSize.height
    )
    tinted.draw(in: dest, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
}

func drawMacOSControlStrip(in oledRect: NSRect) {
    // Authentic macOS Touch Bar Control Strip inside 768x32 OLED well
    let pillBg = NSColor(srgbRed: 46/255, green: 50/255, blue: 59/255, alpha: 1.0)
    let pillBorder = NSColor(srgbRed: 68/255, green: 74/255, blue: 86/255, alpha: 0.9)
    let iconWhite = NSColor(srgbRed: 242/255, green: 245/255, blue: 250/255, alpha: 1.0)
    let mutedWhite = NSColor(srgbRed: 205/255, green: 212/255, blue: 222/255, alpha: 1.0)

    let y = oledRect.minY + 1
    let h: CGFloat = 30
    let r: CGFloat = 5.5

    // Left: Browser/Finder style minimal context pills
    let navRect = NSRect(x: oledRect.minX + 6, y: y, width: 64, height: h)
    drawRoundedRect(navRect, radius: r, fill: pillBg, stroke: pillBorder, lineWidth: 0.75)
    drawSFSymbol("chevron.left", in: NSRect(x: navRect.minX, y: y, width: 32, height: h), color: iconWhite, pointSize: 12, weight: .semibold)
    drawSFSymbol("chevron.right", in: NSRect(x: navRect.minX + 32, y: y, width: 32, height: h), color: NSColor(white: 0.55, alpha: 1.0), pointSize: 12, weight: .semibold)
    // center divider inside nav pill
    NSColor(white: 0.08, alpha: 0.85).setFill()
    NSRect(x: navRect.midX - 0.5, y: y + 4, width: 1, height: h - 8).fill()

    let searchRect = NSRect(x: navRect.maxX + 10, y: y, width: 180, height: h)
    drawRoundedRect(searchRect, radius: r, fill: NSColor(srgbRed: 34/255, green: 38/255, blue: 45/255, alpha: 1.0), stroke: pillBorder, lineWidth: 0.75)
    drawSFSymbol("magnifyingglass", in: NSRect(x: searchRect.minX + 10, y: y, width: 18, height: h), color: mutedWhite, pointSize: 11.5, weight: .medium)
    let searchFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    let searchSize = measureText("Search or enter website", font: searchFont)
    drawText("Search or enter website", at: NSPoint(x: searchRect.minX + 32, y: y + (h - searchSize.height) / 2.0 - 0.5), font: searchFont, color: NSColor(white: 0.68, alpha: 1.0))

    // Divider before Control Strip
    let sepX = oledRect.maxX - 388
    NSColor(srgbRed: 48/255, green: 54/255, blue: 64/255, alpha: 0.9).setFill()
    NSRect(x: sepX, y: y + 4, width: 1, height: h - 8).fill()

    // Right: Expanded Control Strip (Brightness, Mission Control, Media, Volume, Siri)
    var cx = sepX + 12

    // Brightness Down / Up
    let brightRect = NSRect(x: cx, y: y, width: 72, height: h)
    drawRoundedRect(brightRect, radius: r, fill: pillBg, stroke: pillBorder, lineWidth: 0.75)
    drawSFSymbol("sun.min.fill", in: NSRect(x: cx, y: y, width: 36, height: h), color: iconWhite, pointSize: 12)
    drawSFSymbol("sun.max.fill", in: NSRect(x: cx + 36, y: y, width: 36, height: h), color: iconWhite, pointSize: 13.5)
    NSColor(white: 0.08, alpha: 0.85).setFill()
    NSRect(x: brightRect.midX - 0.5, y: y + 5, width: 1, height: h - 10).fill()
    cx += 80

    // Mission Control
    let mcRect = NSRect(x: cx, y: y, width: 38, height: h)
    drawRoundedRect(mcRect, radius: r, fill: pillBg, stroke: pillBorder, lineWidth: 0.75)
    drawSFSymbol("rectangle.3.group", in: mcRect, color: iconWhite, pointSize: 12.5)
    cx += 46

    // Media Play/Pause
    let mediaRect = NSRect(x: cx, y: y, width: 88, height: h)
    drawRoundedRect(mediaRect, radius: r, fill: pillBg, stroke: pillBorder, lineWidth: 0.75)
    drawSFSymbol("backward.fill", in: NSRect(x: cx, y: y, width: 29, height: h), color: iconWhite, pointSize: 10.5)
    drawSFSymbol("playpause.fill", in: NSRect(x: cx + 29, y: y, width: 30, height: h), color: iconWhite, pointSize: 11)
    drawSFSymbol("forward.fill", in: NSRect(x: cx + 59, y: y, width: 29, height: h), color: iconWhite, pointSize: 10.5)
    cx += 96

    // Volume Mute / Down / Up
    let volRect = NSRect(x: cx, y: y, width: 104, height: h)
    drawRoundedRect(volRect, radius: r, fill: pillBg, stroke: pillBorder, lineWidth: 0.75)
    drawSFSymbol("speaker.slash.fill", in: NSRect(x: cx, y: y, width: 34, height: h), color: iconWhite, pointSize: 12)
    drawSFSymbol("speaker.wave.1.fill", in: NSRect(x: cx + 35, y: y, width: 34, height: h), color: iconWhite, pointSize: 12)
    drawSFSymbol("speaker.wave.3.fill", in: NSRect(x: cx + 70, y: y, width: 34, height: h), color: iconWhite, pointSize: 12)
    NSColor(white: 0.08, alpha: 0.85).setFill()
    NSRect(x: cx + 34.5, y: y + 5, width: 1, height: h - 10).fill()
    NSRect(x: cx + 69.5, y: y + 5, width: 1, height: h - 10).fill()
    cx += 112

    // Siri Orb Pill
    let siriRect = NSRect(x: cx, y: y, width: 36, height: h)
    drawRoundedRect(siriRect, radius: r, fill: pillBg, stroke: pillBorder, lineWidth: 0.75)
    let orbRect = NSRect(x: siriRect.midX - 8.5, y: siriRect.midY - 8.5, width: 17, height: 17)
    let orbPath = NSBezierPath(ovalIn: orbRect)
    NSGraphicsContext.saveGraphicsState()
    orbPath.addClip()
    if let grad = NSGradient(colors: [
        NSColor(srgbRed: 56/255, green: 189/255, blue: 248/255, alpha: 1.0),
        NSColor(srgbRed: 129/255, green: 140/255, blue: 248/255, alpha: 1.0),
        NSColor(srgbRed: 232/255, green: 121/255, blue: 249/255, alpha: 1.0),
    ]) {
        grad.draw(in: orbRect, angle: -45)
    }
    NSColor(white: 1.0, alpha: 0.45).setFill()
    NSBezierPath(ovalIn: NSRect(x: orbRect.minX + 3, y: orbRect.minY + 2.5, width: 7, height: 5)).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1.0, alpha: 0.35).setStroke()
    orbPath.lineWidth = 0.8
    orbPath.stroke()
}

func renderScene(_ scene: SceneSpec) -> NSImage {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: W,
        pixelsHigh: H,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: W * 4,
        bitsPerPixel: 32
    ) else {
        fatalError("Failed to allocate bitmap")
    }

    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    let flippedCtx = NSGraphicsContext(cgContext: nsCtx.cgContext, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = flippedCtx

    let cg = nsCtx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.interpolationQuality = .high
    // Flip CG context so y=0 is top
    cg.translateBy(x: 0, y: CGFloat(H))
    cg.scaleBy(x: 1, y: -1)

    // 1. Transparent outer background, bright MacBook Pro Silver Aluminum card
    let cardRect = NSRect(x: 1, y: 1, width: CGFloat(W - 2), height: CGFloat(H - 2))
    let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 16, yRadius: 16)

    NSGraphicsContext.saveGraphicsState()
    cardPath.addClip()

    // Brushed Silver Aluminum vertical metallic gradient
    if let deckGrad = NSGradient(colorsAndLocations:
        (NSColor(srgbRed: 244/255, green: 246/255, blue: 250/255, alpha: 1.0), 0.0),
        (NSColor(srgbRed: 232/255, green: 236/255, blue: 242/255, alpha: 1.0), 0.52),
        (NSColor(srgbRed: 216/255, green: 222/255, blue: 232/255, alpha: 1.0), 1.0)
    ) {
        deckGrad.draw(in: cardRect, angle: 90)
    }

    // Subtle horizontal brushed-aluminum top sheen
    if let sheenGrad = NSGradient(colors: [
        NSColor(white: 1.0, alpha: 0.45),
        NSColor(white: 1.0, alpha: 0.0),
    ]) {
        sheenGrad.draw(in: NSRect(x: 0, y: 0, width: CGFloat(W), height: 46), angle: 90)
    }
    NSGraphicsContext.restoreGraphicsState()

    // Inner 1px top aluminum highlight bevel
    let innerBevelRect = NSRect(x: 2, y: 2, width: CGFloat(W - 4), height: CGFloat(H - 4))
    drawRoundedRect(innerBevelRect, radius: 15, fill: nil, stroke: NSColor(white: 1.0, alpha: 0.65), lineWidth: 1.0)

    // Outer crisp machined card border (clean on both GitHub Light & Dark)
    drawRoundedRect(cardRect, radius: 16, fill: nil, stroke: NSColor(srgbRed: 170/255, green: 180/255, blue: 194/255, alpha: 1.0), lineWidth: 1.5)

    // 2. Band 1 — Top Context Status Header (y = 18..56)
    let headerCenterY: CGFloat = 37.0

    // Semantic live status dot with soft halo
    let haloRect = NSRect(x: 24, y: headerCenterY - 8, width: 16, height: 16)
    scene.accent.alpha(0.18).setFill()
    NSBezierPath(ovalIn: haloRect).fill()
    let dotRect = NSRect(x: 28, y: headerCenterY - 4, width: 8, height: 8)
    scene.accent.nsColor.setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    // Title + separator + Subtitle
    let titleFont = NSFont.systemFont(ofSize: 15.0, weight: .bold)
    let subFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    let titleColor = NSColor(srgbRed: 20/255, green: 27/255, blue: 38/255, alpha: 1.0)
    let subColor = NSColor(srgbRed: 74/255, green: 87/255, blue: 106/255, alpha: 1.0)
    let sepColor = NSColor(srgbRed: 138/255, green: 150/255, blue: 168/255, alpha: 1.0)

    let titleSize = measureText(scene.title, font: titleFont)
    let titleX: CGFloat = 48
    drawText(scene.title, at: NSPoint(x: titleX, y: headerCenterY - titleSize.height / 2.0 - 0.5), font: titleFont, color: titleColor)

    let dotSep = "·"
    let sepSize = measureText(dotSep, font: titleFont)
    let sepX = titleX + titleSize.width + 9
    drawText(dotSep, at: NSPoint(x: sepX, y: headerCenterY - sepSize.height / 2.0 - 0.5), font: titleFont, color: sepColor)

    let subSize = measureText(scene.subtitle, font: subFont)
    let subX = sepX + sepSize.width + 9
    drawText(scene.subtitle, at: NSPoint(x: subX, y: headerCenterY - subSize.height / 2.0 - 0.5), font: subFont, color: subColor)

    // Right Semantic Pill Badge
    let badgeFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .bold)
    let badgeTextSize = measureText(scene.badge, font: badgeFont)
    let badgeW = badgeTextSize.width + 24
    let badgeH: CGFloat = 24
    let badgeRect = NSRect(x: CGFloat(W) - 26 - badgeW, y: headerCenterY - badgeH / 2.0, width: badgeW, height: badgeH)
    drawRoundedRect(
        badgeRect,
        radius: 12,
        fill: NSColor(white: 1.0, alpha: 0.85),
        stroke: scene.accent.alpha(0.42),
        lineWidth: 1.0
    )
    drawText(
        scene.badge,
        at: NSPoint(x: badgeRect.minX + 12, y: badgeRect.midY - badgeTextSize.height / 2.0 - 0.5),
        font: badgeFont,
        color: scene.ink.nsColor
    )

    // 3. Band 2 — MacBook Pro Recessed CNC Touch Bar Trough (y = 66..126)
    let recessRect = NSRect(x: 22, y: 66, width: 916, height: 60)
    // Bright lower CNC catchlight
    drawRoundedRect(
        NSRect(x: recessRect.minX, y: recessRect.minY + 1.5, width: recessRect.width, height: recessRect.height),
        radius: 11,
        fill: NSColor(white: 1.0, alpha: 0.80)
    )
    // Dark upper recessed aluminum bevel
    drawRoundedRect(
        recessRect,
        radius: 11,
        fill: NSColor(srgbRed: 158/255, green: 168/255, blue: 182/255, alpha: 1.0)
    )

    // Deep glossy OLED glass well
    let wellRect = NSRect(x: 24, y: 68, width: 912, height: 56)
    drawRoundedRect(wellRect, radius: 9.5, fill: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1.0))

    // Subtle dark bezel ring inside glass well
    drawRoundedRect(
        NSRect(x: wellRect.minX + 0.5, y: wellRect.minY + 0.5, width: wellRect.width - 1, height: wellRect.height - 1),
        radius: 9,
        fill: nil,
        stroke: NSColor(srgbRed: 34/255, green: 38/255, blue: 46/255, alpha: 0.9),
        lineWidth: 1.0
    )

    // Left hardware ESC keycap
    let escRect = NSRect(x: 35, y: 79, width: 46, height: 34)
    drawRoundedRect(
        escRect,
        radius: 5.5,
        fill: NSColor(srgbRed: 38/255, green: 42/255, blue: 50/255, alpha: 1.0),
        stroke: NSColor(srgbRed: 60/255, green: 66/255, blue: 78/255, alpha: 1.0),
        lineWidth: 0.8
    )
    let escFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    let escSize = measureText("esc", font: escFont)
    drawText("esc", at: NSPoint(x: escRect.midX - escSize.width / 2.0, y: escRect.midY - escSize.height / 2.0 - 0.5), font: escFont, color: NSColor(srgbRed: 232/255, green: 236/255, blue: 242/255, alpha: 1.0))

    // Center OLED Display Strip (768 x 32 exact 24:1)
    let oledRect = NSRect(x: 96, y: 80, width: 768, height: 32)
    if let stripFile = scene.stripFile {
        let stripURL = URL(fileURLWithPath: scaledDir).appendingPathComponent(stripFile)
        guard let stripImage = NSImage(contentsOf: stripURL) else {
            fatalError("Missing strip image: \(stripURL.path)")
        }
        stripImage.draw(in: oledRect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
    } else {
        drawMacOSControlStrip(in: oledRect)
    }

    // Right hardware Touch ID square sensor
    let touchIDRect = NSRect(x: 887, y: 79, width: 34, height: 34)
    drawRoundedRect(
        touchIDRect,
        radius: 6,
        fill: NSColor(srgbRed: 20/255, green: 23/255, blue: 29/255, alpha: 1.0),
        stroke: NSColor(srgbRed: 52/255, green: 58/255, blue: 70/255, alpha: 1.0),
        lineWidth: 1.0
    )
    drawRoundedRect(
        touchIDRect.insetBy(dx: 5, dy: 5),
        radius: 4,
        fill: nil,
        stroke: NSColor(srgbRed: 36/255, green: 41/255, blue: 50/255, alpha: 1.0),
        lineWidth: 1.0
    )

    // Subtle glass sheen across upper quarter of OLED trough (keeps OLED crisp & dark while adding glass realism)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: wellRect, xRadius: 9.5, yRadius: 9.5).addClip()
    if let glassGrad = NSGradient(colors: [
        NSColor(white: 1.0, alpha: 0.055),
        NSColor(white: 1.0, alpha: 0.0),
    ]) {
        glassGrad.draw(in: NSRect(x: wellRect.minX, y: wellRect.minY, width: wellRect.width, height: 15), angle: 90)
    }
    NSGraphicsContext.restoreGraphicsState()

    // 4. Band 3 — Bright macOS Segmented Focus Switcher Strip (y = 144..182)
    let trackRect = NSRect(x: 24, y: 144, width: 912, height: 38)
    // Lower highlight bevel under track
    drawRoundedRect(
        NSRect(x: trackRect.minX, y: trackRect.minY + 1, width: trackRect.width, height: trackRect.height),
        radius: 10,
        fill: NSColor(white: 1.0, alpha: 0.55)
    )
    drawRoundedRect(
        trackRect,
        radius: 10,
        fill: NSColor(srgbRed: 204/255, green: 212/255, blue: 224/255, alpha: 0.72),
        stroke: NSColor(srgbRed: 184/255, green: 194/255, blue: 208/255, alpha: 0.9),
        lineWidth: 1.0
    )

    let tabPad: CGFloat = 4
    let tabCount = tabLabels.count
    let tabWidth = (trackRect.width - tabPad * 2) / CGFloat(tabCount)

    for (idx, label) in tabLabels.enumerated() {
        let isActive = (idx == scene.activeTab)
        let tabRect = NSRect(
            x: trackRect.minX + tabPad + CGFloat(idx) * tabWidth,
            y: trackRect.minY + tabPad,
            width: tabWidth,
            height: trackRect.height - tabPad * 2
        )

        if isActive {
            // Soft subtle shadow under elevated white pill
            let shadowRect = NSRect(x: tabRect.minX, y: tabRect.minY + 1.5, width: tabRect.width, height: tabRect.height)
            drawRoundedRect(shadowRect, radius: 7.5, fill: NSColor(srgbRed: 15/255, green: 23/255, blue: 42/255, alpha: 0.10))
            // Pure white elevated macOS segmented control pill
            drawRoundedRect(
                tabRect,
                radius: 7.5,
                fill: NSColor(white: 1.0, alpha: 0.97),
                stroke: scene.accent.alpha(0.35),
                lineWidth: 1.0
            )
        }

        let font = NSFont.systemFont(ofSize: 12.0, weight: isActive ? .semibold : .medium)
        let textColor = isActive
            ? NSColor(srgbRed: 20/255, green: 27/255, blue: 38/255, alpha: 1.0)
            : NSColor(srgbRed: 86/255, green: 98/255, blue: 116/255, alpha: 1.0)
        let labelSize = measureText(label, font: font)

        var totalContentW = labelSize.width
        let dotW: CGFloat = isActive ? 12 : 0
        var tagW: CGFloat = 0
        let tagFont = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .bold)
        if isActive, let tag = scene.tabTag {
            tagW = measureText(tag, font: tagFont).width + 16
        }
        totalContentW += dotW + tagW

        var curX = tabRect.midX - totalContentW / 2.0
        if isActive {
            let smallDot = NSRect(x: curX, y: tabRect.midY - 3, width: 6, height: 6)
            scene.accent.nsColor.setFill()
            NSBezierPath(ovalIn: smallDot).fill()
            curX += dotW
        }

        drawText(label, at: NSPoint(x: curX, y: tabRect.midY - labelSize.height / 2.0 - 0.5), font: font, color: textColor)
        curX += labelSize.width

        if isActive, let tag = scene.tabTag {
            let tSize = measureText(tag, font: tagFont)
            let pillW = tSize.width + 10
            let pillH: CGFloat = 16
            let pillRect = NSRect(x: curX + 6, y: tabRect.midY - pillH / 2.0, width: pillW, height: pillH)
            drawRoundedRect(pillRect, radius: 5, fill: scene.accent.alpha(0.14))
            drawText(tag, at: NSPoint(x: pillRect.minX + 5, y: pillRect.midY - tSize.height / 2.0 - 0.5), font: tagFont, color: scene.ink.nsColor)
        }
    }

    // 5. Band 4 — Minimal Footer & 8-Scene Carousel Progress Dots (y = 198..224)
    let footerY: CGFloat = 211.0
    let footerLeftFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)
    let footerRightFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
    let leftCopy = "MacBook Pro Touch Bar · Auto-Switches on Focus"
    let rightCopy = "AgentBar v0.5.0"
    let leftSize = measureText(leftCopy, font: footerLeftFont)
    let rightSize = measureText(rightCopy, font: footerRightFont)

    drawText(leftCopy, at: NSPoint(x: 28, y: footerY - leftSize.height / 2.0), font: footerLeftFont, color: NSColor(srgbRed: 96/255, green: 109/255, blue: 128/255, alpha: 1.0))
    drawText(rightCopy, at: NSPoint(x: CGFloat(W) - 28 - rightSize.width, y: footerY - rightSize.height / 2.0), font: footerRightFont, color: NSColor(srgbRed: 72/255, green: 85/255, blue: 104/255, alpha: 1.0))

    // Centered 8-dot progress indicator
    let dotSpacing: CGFloat = 7
    let activeDotW: CGFloat = 18
    let inactiveDotW: CGFloat = 6
    let dotH: CGFloat = 5.5
    let totalDotsW = CGFloat(scenes.count - 1) * inactiveDotW + activeDotW + CGFloat(scenes.count - 1) * dotSpacing
    var dx = CGFloat(W) / 2.0 - totalDotsW / 2.0
    for i in 0..<scenes.count {
        let w = (i == scene.index) ? activeDotW : inactiveDotW
        let dRect = NSRect(x: dx, y: footerY - dotH / 2.0, width: w, height: dotH)
        let color = (i == scene.index) ? scene.accent.nsColor : NSColor(srgbRed: 165/255, green: 175/255, blue: 190/255, alpha: 0.9)
        drawRoundedRect(dRect, radius: dotH / 2.0, fill: color)
        dx += w + dotSpacing
    }

    NSGraphicsContext.restoreGraphicsState()

    let img = NSImage(size: NSSize(width: W, height: H))
    img.addRepresentation(rep)
    return img
}

func savePNG(_ img: NSImage, to filename: String) throws {
    guard let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let pngData = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encoding failed for \(filename)")
    }
    let outPath = URL(fileURLWithPath: outDir).appendingPathComponent(filename)
    try pngData.write(to: outPath)
}

func blendImages(_ from: NSImage, _ to: NSImage, alpha: CGFloat) -> NSImage {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: W,
        pixelsHigh: H,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: W * 4,
        bitsPerPixel: 32
    ) else {
        fatalError("Failed to allocate blend bitmap")
    }
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let rect = NSRect(x: 0, y: 0, width: W, height: H)
    from.draw(in: rect, from: .zero, operation: .copy, fraction: 1.0)
    to.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
    NSGraphicsContext.restoreGraphicsState()
    let img = NSImage(size: NSSize(width: W, height: H))
    img.addRepresentation(rep)
    return img
}

let rendered = scenes.map { renderScene($0) }
let holdDurations: [Double] = [1.40, 1.30, 1.30, 1.30, 1.30, 1.30, 1.40, 1.30]
let fadeSteps: [CGFloat] = [0.25, 0.50, 0.75]

var concatLines = ["ffconcat version 1.0"]
for i in 0..<rendered.count {
    let sceneFile = String(format: "scene-%02d.png", i + 1)
    try savePNG(rendered[i], to: sceneFile)
    concatLines.append("file '\(sceneFile)'")
    concatLines.append(String(format: "duration %.2f", holdDurations[i]))

    let nextIdx = (i + 1) % rendered.count
    for (stepIdx, alpha) in fadeSteps.enumerated() {
        let fadeFile = String(format: "fade-%02d-%d.png", i + 1, stepIdx + 1)
        let blended = blendImages(rendered[i], rendered[nextIdx], alpha: alpha)
        try savePNG(blended, to: fadeFile)
        concatLines.append("file '\(fadeFile)'")
        concatLines.append("duration 0.08")
    }
}
// Trailing reference ensures ffmpeg concat demuxer honors the final duration before -frames:v 32
concatLines.append("file 'scene-01.png'")
try concatLines.joined(separator: "\n").write(
    to: URL(fileURLWithPath: outDir).appendingPathComponent("timeline.ffconcat"),
    atomically: true,
    encoding: .utf8
)
SWIFT

swiftc -framework AppKit -framework CoreGraphics "${WORK_DIR}/compose.swift" -o "${WORK_DIR}/compose"
"${WORK_DIR}/compose" "${SCALED_DIR}" "${FRAMES_DIR}"

echo "[4/4] Encoding lightweight VFR GIF with ffmpeg (32 frames, smooth 0.24s crossfades, 2-pass palette)..."
ffmpeg -y -loglevel error \
  -f concat -safe 0 -i "${FRAMES_DIR}/timeline.ffconcat" \
  -filter_complex "
    [0:v]format=rgba,split[p0][p1];
    [p0]palettegen=max_colors=192:stats_mode=diff:reserve_transparent=1[pal];
    [p1][pal]paletteuse=dither=bayer:bayer_scale=4:alpha_threshold=128:diff_mode=rectangle
  " \
  -fps_mode vfr -frames:v 32 -loop 0 "${OUTPUT}"

SIZE_BYTES=$(stat -f%z "${OUTPUT}")
SIZE_KB=$((SIZE_BYTES / 1024))
echo "Generated ${OUTPUT} (${SIZE_KB} KB)"
