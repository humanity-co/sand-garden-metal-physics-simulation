import AppKit
import QuartzCore

// ----------------------------------------------------------------
// Beautiful glass-morphism environment switcher dock
// Uses mouseDown internally — no NSButton dependency
// ----------------------------------------------------------------
class EnvironmentSwitcherView: NSView {

    private struct Cell {
        let env: Environment
        var frame: NSRect
    }
    private var cells: [Cell] = []
    var activeEnv: Environment = .water { didSet { needsDisplay = true } }
    var onSelect: ((Environment) -> Void)?

    private let buttonW: CGFloat = 108
    private let buttonH: CGFloat = 36
    private let gap:     CGFloat = 8
    private let cornerR: CGFloat = 18

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        buildCells()
        setupBackground()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func buildCells() {
        let envs = Environment.allCases
        let total = buttonW * CGFloat(envs.count) + gap * CGFloat(envs.count - 1)
        var x = (bounds.width - total) / 2
        for env in envs {
            cells.append(Cell(env: env, frame: NSRect(x: x, y: (bounds.height - buttonH) / 2,
                                                       width: buttonW, height: buttonH)))
            x += buttonW + gap
        }
    }

    private func setupBackground() {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        layer?.borderColor     = NSColor.white.withAlphaComponent(0.14).cgColor
        layer?.borderWidth     = 1
        layer?.cornerRadius    = 24
        layer?.shadowColor     = NSColor.black.cgColor
        layer?.shadowOpacity   = 0.55
        layer?.shadowRadius    = 24
        layer?.shadowOffset    = CGSize(width: 0, height: -4)
    }

    // MARK: - Custom drawing (no NSButton)
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        for cell in cells {
            let isActive = (cell.env == activeEnv)
            let path = NSBezierPath(roundedRect: cell.frame, xRadius: cornerR, yRadius: cornerR)

            // Button background
            if isActive {
                activeColor(for: cell.env).withAlphaComponent(0.88).setFill()
            } else {
                NSColor.white.withAlphaComponent(0.07).setFill()
            }
            path.fill()

            // Border
            if !isActive {
                NSColor.white.withAlphaComponent(0.12).setStroke()
                path.lineWidth = 0.5
                path.stroke()
            }

            // Label
            let icon = envIcon(cell.env)
            let text = envShortLabel(cell.env)
            let fg: NSColor = isActive ? .white : NSColor.white.withAlphaComponent(0.45)
            let wt: NSFont.Weight = isActive ? .semibold : .light

            let fullStr = "\(icon)  \(text)"
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: fg,
                .font: NSFont.systemFont(ofSize: 12.5, weight: wt)
            ]
            let str = NSAttributedString(string: fullStr, attributes: attrs)
            let sz  = str.size()
            let tx  = cell.frame.midX - sz.width / 2
            let ty  = cell.frame.midY - sz.height / 2
            str.draw(at: NSPoint(x: tx, y: ty))
        }
        _ = ctx  // suppress warning
    }

    // MARK: - Click handling
    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        for cell in cells {
            if cell.frame.contains(loc) {
                activeEnv = cell.env

                // Pop animation
                let anim = CABasicAnimation(keyPath: "transform.scale")
                anim.fromValue = 0.93; anim.toValue = 1.0; anim.duration = 0.18
                layer?.add(anim, forKey: "pop")
                needsDisplay = true

                onSelect?(cell.env)
                return
            }
        }
    }

    // Helpers
    private func envIcon(_ env: Environment) -> String {
        switch env { case .water: return "◎" ; case .sand: return "◎"
                     case .snow:  return "◎" ; case .space: return "◎" }
    }
    private func envShortLabel(_ env: Environment) -> String {
        switch env { case .water: return "Water"; case .sand: return "Sand"
                     case .snow:  return "Snow";  case .space: return "Space" }
    }
    private func activeColor(for env: Environment) -> NSColor {
        switch env {
        case .water: return NSColor(red: 0.05, green: 0.35, blue: 0.80, alpha: 1)
        case .sand:  return NSColor(red: 0.60, green: 0.42, blue: 0.18, alpha: 1)
        case .snow:  return NSColor(red: 0.35, green: 0.52, blue: 0.78, alpha: 1)
        case .space: return NSColor(red: 0.38, green: 0.10, blue: 0.72, alpha: 1)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return bounds.contains(point) ? self : nil
    }
}
