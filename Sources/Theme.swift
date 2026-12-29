import Cocoa
import CoreText

// MARK: - Тема в стиле рок-усилителя 80–90-х

enum AmpTheme {
    static let tolex = NSColor(srgbRed: 0x17 / 255.0, green: 0x14 / 255.0, blue: 0x1A / 255.0, alpha: 1)
    static let cream = NSColor(srgbRed: 0xEF / 255.0, green: 0xE6 / 255.0, blue: 0xCF / 255.0, alpha: 1)
    static let brass = NSColor(srgbRed: 0xC9 / 255.0, green: 0xA2 / 255.0, blue: 0x4A / 255.0, alpha: 1)
    static let brassDark = NSColor(srgbRed: 0x8F / 255.0, green: 0x6F / 255.0, blue: 0x2E / 255.0, alpha: 1)
    static let red = NSColor(srgbRed: 0xC1 / 255.0, green: 0x12 / 255.0, blue: 0x1F / 255.0, alpha: 1)
    static let ink = NSColor(srgbRed: 0x17 / 255.0, green: 0x14 / 255.0, blue: 0x1A / 255.0, alpha: 1)
    static let creamDim = NSColor(srgbRed: 0xEF / 255.0, green: 0xE6 / 255.0, blue: 0xCF / 255.0, alpha: 0.72)
    static let creamFaint = NSColor(srgbRed: 0xEF / 255.0, green: 0xE6 / 255.0, blue: 0xCF / 255.0, alpha: 0.45)

    static func registerFonts() {
        for name in ["RubikWetPaint-Regular", "Oswald-Variable"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") else { continue }
            var error: Unmanaged<CFError>?
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)
        }
    }

    static func titleFont(_ size: CGFloat) -> NSFont {
        NSFont(name: "RubikWetPaint-Regular", size: size)
            ?? NSFont.systemFont(ofSize: size, weight: .heavy)
    }

    static func bodyFont(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let name: String
        if weight == .bold || weight == .heavy || weight == .black {
            name = "Oswald-Regular_Bold"
        } else if weight == .semibold {
            name = "Oswald-Regular_SemiBold"
        } else if weight == .medium {
            name = "Oswald-Regular_Medium"
        } else if weight == .light || weight == .thin || weight == .ultraLight {
            name = "Oswald-Regular_Light"
        } else {
            name = "Oswald-Regular"
        }
        return NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
    }

    /// Толексовая фактура: мелкие тёмные/светлые точки на почти чёрном фоне.
    static let tolexPattern: NSColor = {
        let w = 64, h = 64
        let image = NSImage(size: NSSize(width: w, height: h))
        image.lockFocus()
        tolex.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        var seed: UInt64 = 0x9E3779B97F4A7C15
        func rnd() -> CGFloat {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return CGFloat(seed % 100000) / 100000.0
        }
        for _ in 0..<520 {
            let x = Int(rnd() * CGFloat(w))
            let y = Int(rnd() * CGFloat(h))
            let light = rnd() > 0.55
            let alpha: CGFloat = light ? 0.03 + rnd() * 0.035 : 0.25 + rnd() * 0.25
            let color = light ? NSColor.white.withAlphaComponent(alpha) : NSColor.black.withAlphaComponent(alpha)
            color.setFill()
            NSRect(x: x, y: y, width: 1, height: 1).fill()
        }
        image.unlockFocus()
        return NSColor(patternImage: image)
    }()
}

final class TolexView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        AmpTheme.tolexPattern.setFill()
        bounds.fill()
    }
}

// MARK: - Кнопки

final class AmpButton: NSButton {
    enum Style { case brass, cream, danger, dark }

    private let style: Style
    private let actionClosure: () -> Void
    private let labelText: String

    init(title: String, style: Style, action: @escaping () -> Void) {
        self.style = style
        self.actionClosure = action
        self.labelText = title
        super.init(frame: .zero)
        self.title = ""
        self.isBordered = false
        self.setButtonType(.momentaryChange)
        self.target = self
        self.action = #selector(fire)
        self.focusRingType = .none
        self.toolTip = title
        self.setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func fire() { actionClosure() }

    override var acceptsFirstResponder: Bool { isEnabled }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }

    override var intrinsicContentSize: NSSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: AmpTheme.bodyFont(12, weight: .bold)]
        let width = (labelText as NSString).size(withAttributes: attrs).width + 30
        return NSSize(width: max(44, ceil(width)), height: 44)
    }

    private var backgroundColor: NSColor {
        switch style {
        case .brass: return AmpTheme.brass
        case .cream: return AmpTheme.cream
        case .danger: return AmpTheme.red
        case .dark: return AmpTheme.tolex
        }
    }
    private var foregroundColor: NSColor {
        switch style {
        case .brass, .cream: return AmpTheme.ink
        case .danger, .dark: return AmpTheme.cream
        }
    }
    private var borderColor: NSColor {
        style == .dark ? AmpTheme.cream : NSColor.black
    }

    override func draw(_ dirtyRect: NSRect) {
        let pressed = (cell as? NSButtonCell)?.isHighlighted ?? false
        let rect = bounds.insetBy(dx: 1, dy: 1).offsetBy(dx: 0, dy: pressed ? -1.5 : 0)
        backgroundColor.setFill()
        rect.fill()
        borderColor.setStroke()
        let border = NSBezierPath(rect: rect)
        border.lineWidth = 2
        border.stroke()
        if window?.firstResponder === self {
            AmpTheme.cream.setStroke()
            let focus = NSBezierPath(rect: rect.insetBy(dx: 3, dy: 3))
            focus.lineWidth = 2
            focus.stroke()
        }
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: AmpTheme.bodyFont(12, weight: .bold),
            .foregroundColor: isEnabled ? foregroundColor : foregroundColor.withAlphaComponent(0.35),
            .paragraphStyle: para
        ]
        let size = (labelText as NSString).size(withAttributes: attrs)
        let textRect = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2 + (pressed ? -1 : 0),
                              width: size.width, height: size.height)
        (labelText as NSString).draw(in: textRect, withAttributes: attrs)
    }
}

// MARK: - Ручки и лампа

final class AmpKnob: NSButton {
    let caption: String
    private let actionClosure: () -> Void
    private var timer: Timer?
    private var angle: CGFloat = 0.0
    private var spinning = false

    init(caption: String, tooltip: String, action: @escaping () -> Void) {
        self.caption = caption
        self.actionClosure = action
        super.init(frame: .zero)
        self.title = ""
        self.isBordered = false
        self.setButtonType(.momentaryChange)
        self.target = self
        self.action = #selector(fire)
        self.focusRingType = .none
        self.toolTip = tooltip
        self.setAccessibilityLabel(caption)
        self.setAccessibilityHelp(tooltip)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func fire() { actionClosure() }

    var isSpinning: Bool {
        get { spinning }
        set {
            guard newValue != spinning else { return }
            spinning = newValue
            if newValue {
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    angle = 0.6
                    needsDisplay = true
                } else {
                    startTimer()
                }
            } else {
                stopTimer()
            }
        }
    }

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: 0.035, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.angle += 0.09
            if self.angle > .pi * 2 { self.angle -= .pi * 2 }
            self.needsDisplay = true
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    deinit { timer?.invalidate() }

    override var acceptsFirstResponder: Bool { isEnabled }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return super.resignFirstResponder() }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let pressed = (cell as? NSButtonCell)?.isHighlighted ?? false
        let diameter = min(56, min(bounds.width, bounds.height - 22))
        let circle = NSRect(x: (bounds.width - diameter) / 2,
                            y: bounds.height - diameter - 2,
                            width: diameter, height: diameter)
        let outer = NSBezierPath(ovalIn: circle.offsetBy(dx: 0, dy: pressed ? -1 : 0))
        NSColor.black.setFill()
        outer.fill()
        let inner = NSBezierPath(ovalIn: circle.insetBy(dx: 3, dy: 3).offsetBy(dx: 0, dy: pressed ? -1 : 0))
        AmpTheme.brass.setFill()
        inner.fill()
        NSColor.black.setStroke()
        inner.lineWidth = 1.2
        inner.stroke()
        // указатель
        let center = NSPoint(x: circle.midX, y: circle.midY - (pressed ? 1 : 0))
        let radius = diameter / 2 - 9
        let pointer = NSBezierPath()
        pointer.move(to: center)
        pointer.line(to: NSPoint(x: center.x + sin(angle) * radius, y: center.y + cos(angle) * radius))
        pointer.lineWidth = 3
        pointer.lineCapStyle = .round
        NSColor.black.setStroke()
        pointer.stroke()
        // подпись
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: AmpTheme.bodyFont(9, weight: .bold),
            .foregroundColor: AmpTheme.ink,
            .paragraphStyle: para
        ]
        let size = (caption as NSString).size(withAttributes: attrs)
        (caption as NSString).draw(in: NSRect(x: 0, y: 4, width: bounds.width, height: size.height),
                                   withAttributes: attrs)
        if window?.firstResponder === self {
            AmpTheme.ink.setStroke()
            let focus = NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 5, yRadius: 5)
            focus.lineWidth = 2
            focus.stroke()
        }
    }
}

final class AmpLampView: NSView {
    var isOn = false { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: 20, height: 20) }

    override func draw(_ dirtyRect: NSRect) {
        if isOn {
            AmpTheme.red.withAlphaComponent(0.30).setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: -2, dy: -2)).fill()
        }
        let oval = NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3))
        (isOn ? AmpTheme.red : AmpTheme.red.withAlphaComponent(0.28)).setFill()
        oval.fill()
        NSColor.black.setStroke()
        oval.lineWidth = 1.5
        oval.stroke()
        NSColor.white.withAlphaComponent(isOn ? 0.55 : 0.18).setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - 3, y: bounds.midY + 1, width: 4, height: 3)).fill()
    }
}

// MARK: - Переключатель

final class AmpToggleButton: NSButton {
    private let actionClosure: () -> Void

    init(isOn: Bool, label: String, action: @escaping () -> Void) {
        self.actionClosure = action
        super.init(frame: .zero)
        self.title = ""
        self.isBordered = false
        self.setButtonType(.toggle)
        self.state = isOn ? .on : .off
        self.target = self
        self.action = #selector(fire)
        self.focusRingType = .none
        self.toolTip = label
        self.setAccessibilityLabel(label)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func fire() { actionClosure() }

    override var acceptsFirstResponder: Bool { isEnabled }
    override var intrinsicContentSize: NSSize { NSSize(width: 44, height: 44) }
    override func draw(_ dirtyRect: NSRect) {
        let track = NSRect(x: bounds.midX - 14, y: bounds.midY - 7, width: 28, height: 14)
        let on = state == .on
        let trackPath = NSBezierPath(roundedRect: track, xRadius: 7, yRadius: 7)
        (on ? AmpTheme.ink : AmpTheme.cream).setFill()
        trackPath.fill()
        NSColor.black.setStroke()
        trackPath.lineWidth = 1.5
        trackPath.stroke()
        let knobSize: CGFloat = 12
        let knobX = on ? track.maxX - knobSize - 1 : track.minX + 1
        let knob = NSBezierPath(ovalIn: NSRect(x: knobX, y: track.minY + 1, width: knobSize, height: knobSize))
        (on ? AmpTheme.brass : AmpTheme.ink).setFill()
        knob.fill()
        if window?.firstResponder === self {
            AmpTheme.red.setStroke()
            let focus = NSBezierPath(ovalIn: bounds.insetBy(dx: 6, dy: 6))
            focus.lineWidth = 2
            focus.stroke()
        }
    }
}
