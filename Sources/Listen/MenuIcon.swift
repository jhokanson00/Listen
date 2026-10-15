import AppKit

/// The menu bar icon: the app icon's sound wave and text cursor, drawn in code so it's
/// sharp at any scale. A template image while idle, so macOS colors it to match the menu
/// bar; while listening the cursor turns red so it's obvious the microphone is on.
enum MenuIcon {
    static func image(listening: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 16)
        let image = NSImage(size: size, flipped: true) { _ in
            // Design units are 220 × 176 (see scripts/make-icon.swift); fit them to 20 × 16.
            let scale = min(size.width / 220, size.height / 176)
            func fill(_ rects: [(CGFloat, CGFloat, CGFloat, CGFloat)], _ color: NSColor) {
                color.setFill()
                for (x, y, w, h) in rects {
                    let r = NSRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale)
                    NSBezierPath(roundedRect: r, xRadius: min(r.width, r.height) / 2,
                                 yRadius: min(r.width, r.height) / 2).fill()
                }
            }
            fill([(0, 70, 18, 36), (30, 44, 18, 88), (60, 20, 18, 136),
                  (90, 52, 18, 72), (120, 34, 18, 108), (150, 62, 18, 52)],
                 listening ? .labelColor : .black)
            fill([(194, 8, 14, 160), (182, 8, 38, 14), (182, 154, 38, 14)],
                 listening ? .systemRed : .black)
            return true
        }
        image.isTemplate = !listening
        image.accessibilityDescription = listening ? "Listen, listening" : "Listen"
        return image
    }
}
