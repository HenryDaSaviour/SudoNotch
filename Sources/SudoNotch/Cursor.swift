import AppKit

/// Makes the rounded screen corners swallow the cursor, like the corners of a real rounded display.
///
/// The system cursor is always drawn above every window, so our black corner shapes can't cover it. Instead, while the
/// pointer is near a corner we hide the real cursor and draw a copy of it in a window that sits just BELOW the corner
/// overlay, so the black corner cuts it off. Clicks still land where the real (hidden) cursor is.
/// Hiding the cursor from a background app needs a private SkyLight connection property; if it isn't available the real
/// cursor simply stays visible and nothing else changes.
final class CursorUnderCorners {
    struct Zone {
        let frame: CGRect
        let radius: CGFloat
        let skip: Set<Corner>   // corners where the real cursor stays visible
    }

    /// The corner overlays sit here; the stand-in cursor sits one level below.
    static let overlayLevel = NSWindow.Level.screenSaver
    private static let standInLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)

    var zones: () -> [Zone] = { [] }

    private var monitors: [Any] = []
    private var window: NSWindow?
    private let imageView = NSImageView()
    private var realCursorHidden = false
    private var refresh: Timer?

    // MARK: lifecycle

    func start() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in self?.update() }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.update(); return e }) { monitors.append(l) }
        // Hand the real cursor back right away if something changes (screen layout, setting turned off, app quitting).
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.stop() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.release() }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        release()
    }

    func settingsChanged() { update() }

    // MARK: geometry

    /// The corner whose danger zone contains the point, if any. The zone is bigger than the corner itself because the
    /// cursor's body hangs off its tip (about 30 pt), so it can overlap the corner while the tip is still outside it.
    static func corner(containing p: CGPoint, in zone: Zone) -> Corner? {
        guard zone.frame.insetBy(dx: -1, dy: -1).contains(p) else { return nil }
        let z = zone.radius + 32
        let l = p.x <= zone.frame.minX + z, r = p.x >= zone.frame.maxX - z
        let b = p.y <= zone.frame.minY + z, t = p.y >= zone.frame.maxY - z
        if l && t { return .topLeft }
        if r && t { return .topRight }
        if l && b { return .bottomLeft }
        if r && b { return .bottomRight }
        return nil
    }

    // MARK: switching

    private func update() {
        let p = NSEvent.mouseLocation
        for zone in zones() {
            if let c = Self.corner(containing: p, in: zone), !zone.skip.contains(c) {
                showStandIn(at: p)
                return
            }
        }
        release()
    }

    private func showStandIn(at p: CGPoint) {
        let cursor = NSCursor.currentSystem ?? NSCursor.arrow
        let image = cursor.image
        if window == nil {
            let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = Self.standInLevel
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            w.contentView = imageView
            window = w
        }
        imageView.image = image
        let hot = cursor.hotSpot   // measured from the image's top-left
        let size = image.size
        window?.setFrame(CGRect(x: p.x - hot.x, y: p.y - (size.height - hot.y), width: size.width, height: size.height), display: false)
        window?.orderFrontRegardless()
        setRealCursorHidden(true)
        // While it's hidden the cursor shape can still change (e.g. over a link), so keep the copy in step.
        if refresh == nil {
            refresh = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.update() }
        }
    }

    private func release() {
        refresh?.invalidate(); refresh = nil
        window?.orderOut(nil)
        setRealCursorHidden(false)
    }

    private func setRealCursorHidden(_ hide: Bool) {
        guard hide != realCursorHidden else { return }
        if hide {
            guard Self.allowBackgroundCursorControl() else { return }   // can't hide it: leave the real cursor alone
            CGDisplayHideCursor(CGMainDisplayID())
        } else {
            CGDisplayShowCursor(CGMainDisplayID())
        }
        realCursorHidden = hide
    }

    /// Lets a background app hide the cursor (SkyLight private API, looked up at runtime).
    private static var backgroundOK: Bool?
    private static func allowBackgroundCursorControl() -> Bool {
        if let ok = backgroundOK { return ok }
        typealias MainConn = @convention(c) () -> Int32
        typealias SetProp = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        var ok = false
        if let h = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
           let mc = dlsym(h, "SLSMainConnectionID"), let sp = dlsym(h, "SLSSetConnectionProperty") {
            let cid = unsafeBitCast(mc, to: MainConn.self)()
            ok = unsafeBitCast(sp, to: SetProp.self)(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue) == 0
        }
        backgroundOK = ok
        return ok
    }
}
