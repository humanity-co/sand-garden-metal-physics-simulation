import AppKit
import MetalKit

class WindowController {
    var window: NSWindow!

    init() {
        let screenRect = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        window = NSWindow(contentRect: screenRect,
                          styleMask: [.borderless, .resizable],
                          backing: .buffered,
                          defer: false)

        window.title             = "Sand Garden"
        window.backgroundColor   = .black
        window.level             = .normal
        window.isOpaque          = true
        window.hasShadow         = false
        window.collectionBehavior = [.fullScreenPrimary, .ignoresCycle]

        let container = NSView(frame: window.contentView!.bounds)
        container.autoresizingMask = [.width, .height]

        // Metal rendering surface
        let metalView = MetalView(frame: container.bounds, device: MTLCreateSystemDefaultDevice())
        metalView.autoresizingMask = [.width, .height]
        container.addSubview(metalView)

        // HUD overlay — hint text at top
        let hud = HUDView(frame: container.bounds)
        hud.autoresizingMask = [.width, .height]
        container.addSubview(hud)

        // Input capture sits on top of everything
        let input = InputManager(frame: container.bounds)
        input.autoresizingMask = [.width, .height]
        container.addSubview(input)

        window.contentView = container
        window.makeFirstResponder(input)
    }

    func showWindow() {
        window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.window.toggleFullScreen(nil)
        }
    }
}

// ---------------------------------------------------------------
// HUD: minimal contextual overlay
// ---------------------------------------------------------------
class HUDView: NSView {

    private var titleLabel: NSTextField!
    private var hintLabel: NSTextField!

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupLabels()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupLabels() {
        // App title — top center
        titleLabel = makeLabel("S A N D   G A R D E N",
                               size: 13, weight: .ultraLight, alpha: 0.45)
        titleLabel.frame = NSRect(x: 0, y: bounds.height - 50, width: bounds.width, height: 30)
        titleLabel.autoresizingMask = [.width, .minYMargin]
        addSubview(titleLabel)

        // Hint — bottom center
        let hints = "Space / 1–4 to switch world   •   ESC to exit   •   Press deeper to carve further"
        hintLabel = makeLabel(hints, size: 11, weight: .ultraLight, alpha: 0.30)
        hintLabel.frame = NSRect(x: 0, y: 24, width: bounds.width, height: 22)
        hintLabel.autoresizingMask = [.width, .maxYMargin]
        addSubview(hintLabel)
    }

    private func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) -> NSTextField {
        let lbl = NSTextField(labelWithString: text)
        lbl.font           = NSFont.systemFont(ofSize: size, weight: weight)
        lbl.textColor      = NSColor.white.withAlphaComponent(alpha)
        lbl.backgroundColor = .clear
        lbl.alignment      = .center
        lbl.isBezeled      = false
        lbl.isEditable     = false
        lbl.isSelectable   = false
        return lbl
    }

    // The HUD should pass all events through
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
