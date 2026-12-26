import Cocoa
import Speech
import Combine
import QuartzCore

// MARK: - Live Caption Overlay

/// A borderless, click-through caption bar that shows the recognized text live
/// as you speak. It appears only on the display that currently contains the
/// mouse cursor, and its size, edge (top/bottom) and alignment (left/center/
/// right) are all user-configurable.
final class CaptionOverlayController {
    static let shared = CaptionOverlayController()

    private enum FadeMode { case none, fadingIn, fadingOut }

    private var panel: NSPanel?
    private var textClip: NSView?
    private var label: NSTextField?
    private var fadeMaskLayer: CAGradientLayer?
    private var hideTimer: Timer?
    private var fadeTimer: Timer?
    private var activeScreen: NSScreen?
    private var fadeMode: FadeMode = .none
    private var sessionShown = false
    private var recordingActive = false
    private var currentText = ""
    private var currentFinal = false

    private let hPad: CGFloat = 7         // box hugs the text — only a few px wider
    private let vPad: CGFloat = 4
    private let corner: CGFloat = 6
    private let sideMargin: CGFloat = 8   // hard right/left block inset from screen edge
    private let edgeMargin: CGFloat = 3   // distance from the top/bottom of the screen

    private let enabledKey    = "captionEnabled"
    private let fontSizeKey   = "captionFontSize"
    private let positionKey   = "captionPosition"    // "top" | "bottom"
    private let alignmentKey  = "captionAlignment"   // "left" | "center" | "right"
    private let backgroundKey = "captionBackground"  // Bool — draw the pill or not
    private let opacityKey    = "captionOpacity"     // Double 0…1 — pill translucency
    private let windowShadowKey = "captionWindowShadow" // Bool — draw the panel's drop shadow
    private let textColorKey   = "captionTextColor"   // hex string
    private let textOpacityKey = "captionTextOpacity" // Double 0…1

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            if newValue { preview() } else { onMain { self.hideNow() } }
        }
    }

    var fontSize: CGFloat {
        get { CGFloat(UserDefaults.standard.object(forKey: fontSizeKey) as? Int ?? 32) }
        set {
            UserDefaults.standard.set(Int(newValue), forKey: fontSizeKey)
            onMain { self.applyStyle(); self.reposition() }
        }
    }

    var position: String {
        get { UserDefaults.standard.string(forKey: positionKey) ?? "bottom" }
        set {
            UserDefaults.standard.set(newValue, forKey: positionKey)
            onMain { self.reposition() }
        }
    }

    var alignment: String {
        get { UserDefaults.standard.string(forKey: alignmentKey) ?? "center" }
        set {
            UserDefaults.standard.set(newValue, forKey: alignmentKey)
            onMain { self.applyStyle(); self.reposition() }
        }
    }

    var showBackground: Bool {
        get { UserDefaults.standard.object(forKey: backgroundKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: backgroundKey)
            // Re-render text too: the shadow softens when the pill is hidden.
            onMain { self.applyBackground(); self.applyStyle() }
        }
    }

    /// Caption text color (defaults to white).
    var textColor: NSColor {
        get { NSColor(hexString: UserDefaults.standard.string(forKey: textColorKey) ?? "#FFFFFF") ?? .white }
        set {
            UserDefaults.standard.set(newValue.hexString, forKey: textColorKey)
            onMain { self.applyStyle() }
        }
    }

    /// Caption text opacity, 0…1.
    var textOpacity: Double {
        get { UserDefaults.standard.object(forKey: textOpacityKey) as? Double ?? 1.0 }
        set {
            UserDefaults.standard.set(newValue, forKey: textOpacityKey)
            onMain { self.applyStyle() }
        }
    }

    /// Opacity of the pill background, 0 (fully clear) … 1 (solid).
    var backgroundOpacity: Double {
        get { UserDefaults.standard.object(forKey: opacityKey) as? Double ?? 0.3 }
        set {
            UserDefaults.standard.set(newValue, forKey: opacityKey)
            onMain { self.applyBackground() }
        }
    }

    /// The panel's own drop shadow — what Chase calls the "shadow window." Turn
    /// this off (with Background off too) to make the caption pure floating text.
    var showWindowShadow: Bool {
        get { UserDefaults.standard.object(forKey: windowShadowKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: windowShadowKey)
            onMain { self.panel?.hasShadow = newValue; self.reposition() }
        }
    }

    /// Called when dictation starts — lock onto the cursor's screen, but don't
    /// show anything until the first words actually arrive.
    func begin() {
        guard enabled else { return }
        onMain {
            self.cancelTimers()
            self.fadeMode = .none
            self.sessionShown = false
            self.recordingActive = true
            self.ensurePanel()
            self.applyBackground()
            self.panel?.alphaValue = 1.0
            self.activeScreen = self.screenWithCursor() ?? NSScreen.main
            self.setText("", final: false)
            self.panel?.orderOut(nil)
        }
    }

    /// Live recognized text as it's spoken. `final` = the engine has committed it.
    /// Text can arrive DURING recording (Apple, streamed word-by-word) or AFTER
    /// the key is released (Whisper/Moonshine, transcribed on stop) — both work.
    func update(_ rawText: String, final: Bool = false) {
        guard enabled else { return }
        // Strip sound/scene annotation tokens ([BLANK_AUDIO], [coughing],
        // (music), ♪ …) so they never flash across the caption bar.
        let text = SpeechManager.cleanTranscript(rawText)
        guard !text.isEmpty else { return }
        onMain {
            // New text cancels any in-progress fade-out so it's shown solidly.
            if self.fadeMode == .fadingOut {
                self.fadeTimer?.invalidate(); self.fadeTimer = nil
                self.fadeMode = .none
                self.panel?.alphaValue = 1.0
            }
            self.hideTimer?.invalidate(); self.hideTimer = nil
            self.ensurePanel()
            if self.activeScreen == nil { self.activeScreen = self.screenWithCursor() ?? NSScreen.main }
            self.setText(text, final: final)
            self.reposition()

            if !self.sessionShown {
                self.sessionShown = true
                self.startFadeIn(duration: 0.2)
            } else if self.fadeMode == .none {
                self.panel?.alphaValue = 1.0
                self.panel?.orderFrontRegardless()
            }

            // If the key was already released, this is trailing text (e.g. a
            // Whisper transcript landing after stop): hold briefly, then fade.
            if !self.recordingActive {
                self.armHide(delay: 1.0)
            }
        }
    }

    /// Called when the key is released. If the caption is already on screen
    /// (live text), fade it out now over one second. If nothing is showing yet
    /// (Whisper still transcribing), a trailing update() will show-then-fade it.
    func end() {
        onMain {
            self.recordingActive = false
            guard let panel = self.panel, panel.isVisible, self.fadeMode != .fadingOut else { return }
            self.armHide(delay: 0.0)
        }
    }

    /// Briefly show sample text so settings changes are visible without dictating.
    func preview() {
        guard enabled else { return }
        onMain {
            self.cancelTimers()
            self.fadeMode = .none
            self.sessionShown = true
            self.recordingActive = false
            self.ensurePanel()
            self.applyBackground()
            self.activeScreen = self.screenWithCursor() ?? NSScreen.main
            self.setText("Live caption preview", final: true)
            self.reposition()
            self.startFadeIn(duration: 0.2)
            // Hold for a moment, then demo the same one-second fade-out.
            self.hideTimer = Timer.scheduledTimer(withTimeInterval: 1.3, repeats: false) { [weak self] _ in
                self?.startFadeOut(duration: 1.0)
            }
        }
    }

    // MARK: - Internals

    private func cancelTimers() {
        hideTimer?.invalidate(); hideTimer = nil
        fadeTimer?.invalidate(); fadeTimer = nil
    }

    /// Schedule the fade-out: immediately (delay 0) or after a short hold.
    private func armHide(delay: TimeInterval) {
        hideTimer?.invalidate(); hideTimer = nil
        if delay <= 0 {
            startFadeOut(duration: 1.0)
        } else {
            hideTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
                self?.startFadeOut(duration: 1.0)
            }
        }
    }

    /// Fade the panel's opacity from 0 to 1 over `duration` as it appears.
    private func startFadeIn(duration: TimeInterval) {
        guard let panel = panel else { return }
        fadeTimer?.invalidate()
        fadeMode = .fadingIn
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        let steps = 12
        let interval = max(0.01, duration / Double(steps))
        var current = 0
        fadeTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] t in
            guard let self = self, let panel = self.panel else { t.invalidate(); return }
            current += 1
            panel.alphaValue = min(1.0, CGFloat(current) / CGFloat(steps))
            if current >= steps {
                t.invalidate()
                self.fadeTimer = nil
                self.fadeMode = .none
                panel.alphaValue = 1.0
            }
        }
    }

    /// Fade the panel's opacity to zero over `duration`, then hide and reset.
    private func startFadeOut(duration: TimeInterval) {
        guard let panel = panel else { return }
        fadeTimer?.invalidate()
        fadeMode = .fadingOut
        let steps = 30
        let interval = max(0.01, duration / Double(steps))
        let startAlpha = panel.alphaValue
        var current = 0
        fadeTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] t in
            guard let self = self, let panel = self.panel else { t.invalidate(); return }
            current += 1
            let progress = CGFloat(current) / CGFloat(steps)
            panel.alphaValue = startAlpha * (1 - progress)
            if current >= steps {
                t.invalidate()
                self.fadeTimer = nil
                self.fadeMode = .none
                self.sessionShown = false
                panel.orderOut(nil)
                panel.alphaValue = 1.0
            }
        }
    }

    private func hideNow() {
        cancelTimers()
        fadeMode = .none
        sessionShown = false
        panel?.orderOut(nil)
        panel?.alphaValue = 1.0
    }

    private func onMain(_ block: @escaping () -> Void) {
        if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
    }

    private func screenWithCursor() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
    }

    private func ensurePanel() {
        if panel != nil { return }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = showWindowShadow
        p.ignoresMouseEvents = true
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        // Pill background (rounded, solid — stays crisp).
        let bg = NSView()
        bg.wantsLayer = true
        bg.layer?.cornerRadius = corner
        bg.layer?.masksToBounds = true

        // Transparent clip that holds the text and carries the left-edge fade
        // mask, so only the TEXT dissolves on the left, not the pill itself.
        let clip = NSView()
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true

        let lbl = NSTextField(labelWithString: "")
        lbl.isEditable = false
        lbl.isBordered = false
        lbl.drawsBackground = false
        lbl.isSelectable = false
        lbl.usesSingleLineMode = true
        lbl.maximumNumberOfLines = 1
        lbl.lineBreakMode = .byClipping   // never wrap, never ellipsize — just clip
        lbl.cell?.wraps = false
        lbl.cell?.isScrollable = true
        lbl.textColor = .white

        clip.addSubview(lbl)
        bg.addSubview(clip)
        p.contentView = bg
        self.panel = p
        self.textClip = clip
        self.label = lbl
        applyStyle()
        applyBackground()
    }

    private func applyBackground() {
        guard let bg = panel?.contentView else { return }
        let alpha = showBackground ? CGFloat(backgroundOpacity) : 0.0
        bg.layer?.backgroundColor = NSColor(white: 0.0, alpha: alpha).cgColor
    }

    private func applyStyle() {
        guard let lbl = label else { return }
        // Text is positioned manually (right-anchored) in reposition(), so the
        // label's own alignment is left within its exact-fit frame.
        lbl.alignment = .left
        // Rebuild attributed text so font-size / setting changes restyle live.
        renderText()
    }

    private func setText(_ text: String, final: Bool) {
        currentText = text
        currentFinal = final
        renderText()
    }

    /// White + shadow text, every word fully solid (no dimming) — words simply
    /// appear one after another as they're recognized, like VNOCH.
    private func renderText() {
        guard let lbl = label else { return }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)

        let shadow = NSShadow()
        if showBackground {
            // Over the pill: strong shadow for punch.
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.95)
            shadow.shadowBlurRadius = 4
            shadow.shadowOffset = NSSize(width: 0, height: -1)
        } else {
            // No pill: a subtle shadow, just enough contrast against the screen.
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -1)
        }

        lbl.attributedStringValue = NSAttributedString(string: currentText, attributes: [
            .font: font,
            .foregroundColor: textColor.withAlphaComponent(CGFloat(textOpacity)),
            .shadow: shadow,
        ])
    }

    private func reposition() {
        guard let panel = panel, let lbl = label, let clip = textClip, let bg = panel.contentView else { return }
        guard let screen = activeScreen ?? screenWithCursor() ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame

        // The pill can grow until it spans (almost) the whole screen width. That
        // right edge is the "hard block": once reached, the bar stops widening
        // and new words push the older text off the left edge (single line).
        let maxWidth = max(120, vf.width - sideMargin * 2)

        // Measure the full, single-line text width (unbounded — never wraps).
        let unbounded = CGFloat.greatestFiniteMagnitude
        let full = lbl.sizeThatFits(NSSize(width: unbounded, height: unbounded))
        let textW: CGFloat = ceil(full.width)
        let textH: CGFloat = ceil(full.height)

        let panelW = min(textW + hPad * 2, maxWidth)
        // Vertical padding grows with the font, plus headroom for the text's drop
        // shadow, so large captions aren't cropped by the pill (the "shadow window").
        let vpad = max(vPad, ceil(fontSize * 0.22))
        let shadowRoom: CGFloat = ceil(fontSize * 0.12) + 4
        let panelH = textH + vpad * 2 + shadowRoom
        let innerW = panelW - hPad * 2

        // Right-anchor the text: its right edge sits at the inner right padding;
        // when the text is wider than the pill, labelX goes negative and the
        // left of the text runs off the edge. Vertically center it so the shadow
        // has equal room above and below.
        let labelX = hPad + (innerW - textW)
        let labelY = (panelH - textH) / 2
        lbl.frame = NSRect(x: labelX, y: labelY, width: textW, height: textH)

        // Horizontal placement. "center" starts centered and expands outward
        // until it hits the hard block; "left"/"right" pin to that edge.
        var x: CGFloat
        switch alignment {
        case "left":  x = vf.minX + sideMargin
        case "right": x = vf.maxX - sideMargin - panelW
        default:      x = vf.midX - panelW / 2
        }
        x = max(vf.minX + sideMargin, min(x, vf.maxX - sideMargin - panelW))

        // Vertical placement — a few px from the chosen edge.
        let y: CGFloat = (position == "top")
            ? vf.maxY - edgeMargin - panelH
            : vf.minY + edgeMargin

        panel.setFrame(NSRect(x: x, y: y, width: panelW, height: panelH), display: true)

        // Layer geometry changes without implicit animations (avoid flicker).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bg.frame = NSRect(x: 0, y: 0, width: panelW, height: panelH)
        clip.frame = NSRect(x: 0, y: 0, width: panelW, height: panelH)

        // Soft gradient fade on the left edge — only when text overflows, so
        // words dissolve into transparency as they scroll off instead of a
        // hard cut.
        let overflow = textW > innerW + 0.5
        if overflow {
            let fadeWidth = min(max(fontSize * 1.8, 36), panelW * 0.35)
            let frac = max(0.02, min(0.6, fadeWidth / panelW))
            let mask = fadeMaskLayer ?? CAGradientLayer()
            mask.startPoint = CGPoint(x: 0, y: 0.5)
            mask.endPoint = CGPoint(x: 1, y: 0.5)
            mask.colors = [
                NSColor(white: 1, alpha: 0).cgColor,
                NSColor(white: 1, alpha: 1).cgColor,
                NSColor(white: 1, alpha: 1).cgColor,
            ]
            mask.locations = [0.0, NSNumber(value: Double(frac)), 1.0]
            mask.frame = CGRect(x: 0, y: 0, width: panelW, height: panelH)
            fadeMaskLayer = mask
            clip.layer?.mask = mask
        } else {
            clip.layer?.mask = nil
        }
        CATransaction.commit()
    }
}
