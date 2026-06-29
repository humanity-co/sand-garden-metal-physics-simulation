import AppKit

class InputManager: NSView {

    let haptic = NSHapticFeedbackManager.defaultPerformer

    private var lastHapticPressure: Float = 0
    private var lastStage: Int = 0
    private var switcher: EnvironmentSwitcherView!

    // Global key monitor — works regardless of first-responder state
    private var keyMonitor: Any?

    // ----------------------------------------------------------------
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setupSwitcher()
        setupKeyMonitor()
    }
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
    }

    // ----------------------------------------------------------------
    // MARK: - Switcher
    private func setupSwitcher() {
        let dockW: CGFloat = 500
        let dockH: CGFloat = 54
        let dockX = (bounds.width - dockW) / 2
        let dockY: CGFloat = 28

        switcher = EnvironmentSwitcherView(
            frame: NSRect(x: dockX, y: dockY, width: dockW, height: dockH))
        switcher.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        switcher.onSelect = { [weak self] env in
            self?.applyEnvironment(env)
        }
        addSubview(switcher)
    }

    // ----------------------------------------------------------------
    // MARK: - Key Monitor (global, no first-responder dependency)
    private func setupKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            switch event.keyCode {
            case 53: NSApplication.shared.terminate(self); return nil   // ESC
            case 49: self.cycleEnvironment(); return nil                 // Space
            case 18: self.applyEnvironment(.water); return nil           // 1
            case 19: self.applyEnvironment(.sand);  return nil           // 2
            case 20: self.applyEnvironment(.snow);  return nil           // 3
            case 21: self.applyEnvironment(.space); return nil           // 4
            default: return event
            }
        }
    }

    private func applyEnvironment(_ env: Environment) {
        MetalView.shared?.switchEnvironment(to: env)
        switcher.activeEnv = env
        showToast(env.label)
    }

    private func cycleEnvironment() {
        guard let mv = MetalView.shared else { return }
        let all  = Environment.allCases
        let next = all[(all.firstIndex(of: mv.currentEnv)! + 1) % all.count]
        applyEnvironment(next)
    }

    // ----------------------------------------------------------------
    // MARK: - HitTest — route to switcher region, self for everything else
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Convert point to switcher's coordinate space
        let inSwitcher = convert(point, to: switcher)
        if switcher.bounds.contains(inSwitcher) {
            return switcher.hitTest(inSwitcher)
        }
        return self
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        let img = NSImage(size: NSSize(width: 1, height: 1))
        img.lockFocus(); img.unlockFocus()
        addCursorRect(bounds, cursor: NSCursor(image: img, hotSpot: .zero))
        addCursorRect(switcher.frame, cursor: .arrow)
    }

    // ----------------------------------------------------------------
    // MARK: - Physics Mouse Events
    override func mouseDown(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if switcher.frame.contains(loc) { return }   // let switcher handle it
        handlePhysics(event, active: true)
        haptic.perform(.generic, performanceTime: .default)
    }

    override func mouseDragged(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if switcher.frame.contains(loc) { return }
        handlePhysics(event, active: true)
    }

    override func mouseUp(with event: NSEvent) {
        handlePhysics(event, active: false)
        MetalView.shared?.deactivatePointer()
    }

    override func rightMouseDown(with event: NSEvent) {
        cycleEnvironment()
    }

    override func pressureChange(with event: NSEvent) {
        let loc = convert(event.locationInWindow, from: nil)
        if switcher.frame.contains(loc) { return }
        handlePhysics(event, active: true)

        let p     = event.pressure
        let stage = Int(event.stage)
        if p > lastHapticPressure + 0.25 {
            haptic.perform(.generic, performanceTime: .default)
            lastHapticPressure = p
        }
        if stage != lastStage {
            if stage == 2 { haptic.perform(.levelChange, performanceTime: .default) }
            lastStage = stage
        }
    }

    private func handlePhysics(_ event: NSEvent, active: Bool) {
        let loc = convert(event.locationInWindow, from: nil)
        MetalView.shared?.updatePointer(
            x: loc.x, y: loc.y,
            pressure: CGFloat(event.pressure),
            active: active)
        if !active { lastHapticPressure = 0 }
    }

    // ----------------------------------------------------------------
    // MARK: - Toast
    private var toastLabel: NSTextField?
    private var toastTimer: Timer?

    private func showToast(_ text: String) {
        toastLabel?.removeFromSuperview()
        toastTimer?.invalidate()

        let label = NSTextField(labelWithString: text)
        label.font          = NSFont.systemFont(ofSize: 16, weight: .ultraLight)
        label.textColor     = NSColor.white.withAlphaComponent(0.80)
        label.backgroundColor = .clear
        label.isBezeled     = false
        label.isEditable    = false
        label.sizeToFit()
        label.frame.origin  = CGPoint(x: (bounds.width - label.frame.width) / 2, y: 110)
        label.alphaValue    = 0
        addSubview(label)
        toastLabel = label

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.3
            label.animator().alphaValue = 1.0
        }) {
            self.toastTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.5
                    label.animator().alphaValue = 0
                }) { label.removeFromSuperview() }
            }
        }
    }
}
