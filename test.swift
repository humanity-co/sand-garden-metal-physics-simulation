import AppKit

class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400),
                          styleMask: [.titled, .closable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Test Window"
        window.makeKeyAndOrderFront(nil)
        
        let view = PressureView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(view)
    }
}

class PressureView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }
    
    override func pressureChange(with event: NSEvent) {
        print("Pressure changed: \(event.pressure)")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
