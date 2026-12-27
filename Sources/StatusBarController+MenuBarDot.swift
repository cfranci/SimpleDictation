import Cocoa
import Combine
import UniformTypeIdentifiers

extension StatusBarController {
    func startDotAnimation() {
        guard dotAnimTimer == nil else { return }
        renderDotFrame()   // show a frame immediately
        dotAnimTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.dotPhase += 0.18 * DotSettings.speedMultiplier
            self.renderDotFrame()
        }
    }

    func stopDotAnimation() {
        dotAnimTimer?.invalidate()
        dotAnimTimer = nil
    }

    func renderDotFrame() {
        guard let button = statusItem?.button else { return }
        if let img = DotEffect.image(style: DotSettings.style, motions: DotSettings.motions,
                                     phase: dotPhase, customHue: DotSettings.customHue,
                                     size: 18, opacity: DotSettings.opacity) {
            img.isTemplate = false   // colorful, not a template glyph
            button.image = img
        }
    }

    func createDashImage() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 2.0
            path.move(to: NSPoint(x: 4, y: rect.midY))
            path.line(to: NSPoint(x: 14, y: rect.midY))
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }
}
