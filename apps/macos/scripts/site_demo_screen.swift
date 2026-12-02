// An invented screen for the website screenshots of the video export: a task board of a sprint planning.
// No real meeting, names or data. Usage: swift site_demo_screen.swift <out.png> <en|sk>
import AppKit

let args = CommandLine.arguments
let out = URL(fileURLWithPath: args[1])
let sk = args.count > 2 && args[2] == "sk"
let width = 1920, height = 1200

let texts = sk ? (
    title: "Sprint 42 – plánovanie",
    columns: ["Na rade", "Rozpracované", "Hotové"],
    cards: [["Export do PDF", "Nové nastavenia tímu", "Oprava prihlásenia", "Rýchlejšie hľadanie"],
            ["Nový onboarding", "Tmavý režim"],
            ["Notifikácie e-mailom", "Import z CSV", "Zálohy každú noc"]],
    goal: "Cieľ sprintu: nový onboarding do 15. decembra"
) : (
    title: "Sprint 42 – planning",
    columns: ["To do", "In progress", "Done"],
    cards: [["Export to PDF", "New team settings", "Fix the sign-in", "Faster search"],
            ["New onboarding", "Dark mode"],
            ["Email notifications", "Import from CSV", "Nightly backups"]],
    goal: "Sprint goal: new onboarding by December 15"
)

let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
    func fill(_ rect: NSRect, _ color: NSColor, radius: CGFloat = 0) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }
    func text(_ string: String, _ point: NSPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black) {
        string.draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }
    let background = NSColor(calibratedRed: 0.95, green: 0.96, blue: 0.98, alpha: 1)
    let accents = [NSColor.systemBlue, NSColor.systemOrange, NSColor.systemGreen]
    fill(NSRect(x: 0, y: 0, width: width, height: height), background)
    // Window bar and app header.
    fill(NSRect(x: 0, y: 0, width: width, height: 44), NSColor(calibratedWhite: 0.88, alpha: 1))
    for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
        fill(NSRect(x: 20 + i * 26, y: 14, width: 16, height: 16), color, radius: 8)
    }
    fill(NSRect(x: 0, y: 44, width: width, height: 96), .white)
    text(texts.title, NSPoint(x: 60, y: 68), size: 40, weight: .bold)
    text(texts.goal, NSPoint(x: 1100, y: 80), size: 24, color: .darkGray)
    // Columns with cards.
    let columnWidth: CGFloat = 560
    for (c, name) in texts.columns.enumerated() {
        let x = 60 + CGFloat(c) * (columnWidth + 40)
        fill(NSRect(x: x, y: 180, width: columnWidth, height: 960), NSColor(calibratedWhite: 0.9, alpha: 1), radius: 18)
        fill(NSRect(x: x + 24, y: 212, width: 14, height: 14), accents[c], radius: 7)
        text(name, NSPoint(x: x + 50, y: 200), size: 30, weight: .semibold, color: .darkGray)
        for (r, card) in texts.cards[c].enumerated() {
            let y = 270 + CGFloat(r) * 190
            fill(NSRect(x: x + 20, y: y, width: columnWidth - 40, height: 160), .white, radius: 14)
            fill(NSRect(x: x + 20, y: y, width: 10, height: 160), accents[c], radius: 4)
            text(card, NSPoint(x: x + 54, y: y + 28), size: 30, weight: .medium)
            fill(NSRect(x: x + 54, y: y + 92, width: columnWidth - 200, height: 14), NSColor(calibratedWhite: 0.88, alpha: 1), radius: 7)
            fill(NSRect(x: x + 54, y: y + 120, width: columnWidth - 300, height: 14), NSColor(calibratedWhite: 0.92, alpha: 1), radius: 7)
            fill(NSRect(x: x + columnWidth - 100, y: y + 96, width: 44, height: 44), accents[(c + r) % 3].withAlphaComponent(0.35), radius: 22)
        }
    }
    return true
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: out)
