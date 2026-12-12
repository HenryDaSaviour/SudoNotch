import AppKit
import QuartzCore
import Combine

// MARK: - Overlay view: the rounded black screen corners

final class CornerView: NSView {
    private var shapes: [Corner: CAShapeLayer] = [:]
    var radius: CGFloat = 12 { didSet { updatePaths() } }
    var visibleCorners = Set(Corner.allCases) { didSet { shapes.forEach { $0.value.isHidden = !visibleCorners.contains($0.key) } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = false
        for c in Corner.allCases {
            let l = CAShapeLayer()
            l.fillColor = NSColor.black.cgColor
            layer?.addSublayer(l)
            shapes[c] = l
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        updatePaths()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Black fill between the screen corner and a quarter circle of the given radius.
    func cornerPath(_ c: Corner, radius r: CGFloat) -> CGPath {
        let w = bounds.width, h = bounds.height
        let p = CGMutablePath()
        switch c {
        case .topLeft:
            p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: r, y: h))
            p.addArc(center: CGPoint(x: r, y: h - r), radius: r, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
        case .topRight:
            p.move(to: CGPoint(x: w, y: h)); p.addLine(to: CGPoint(x: w - r, y: h))
            p.addArc(center: CGPoint(x: w - r, y: h - r), radius: r, startAngle: .pi / 2, endAngle: 0, clockwise: true)
        case .bottomLeft:
            p.move(to: .zero); p.addLine(to: CGPoint(x: 0, y: r))
            p.addArc(center: CGPoint(x: r, y: r), radius: r, startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: false)
        case .bottomRight:
            p.move(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w - r, y: 0))
            p.addArc(center: CGPoint(x: w - r, y: r), radius: r, startAngle: 3 * .pi / 2, endAngle: 2 * .pi, clockwise: false)
        }
        p.closeSubpath()
        return p
    }

    func point(of c: Corner) -> CGPoint {
        switch c {
        case .topLeft: return CGPoint(x: 0, y: bounds.height)
        case .topRight: return CGPoint(x: bounds.width, y: bounds.height)
        case .bottomLeft: return .zero
        case .bottomRight: return CGPoint(x: bounds.width, y: 0)
        }
    }

    private func updatePaths() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for c in Corner.allCases {
            shapes[c]?.frame = bounds
            shapes[c]?.path = cornerPath(c, radius: radius)
        }
        CATransaction.commit()
    }
}

// MARK: - Controller

final class ScreenCornerController {
    let settings = AppSettings.shared
    private var windows: [CGDirectDisplayID: (NSWindow, CornerView)] = [:]
    private var bag = Set<AnyCancellable>()
    private let cursor = CursorUnderCorners()

    func start() {
        rebuild()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.rebuild() }
        settings.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.applySettings() } }.store(in: &bag)
        cursor.zones = { [weak self] in self?.cursorZones() ?? [] }
        cursor.start()
    }

    func stop() { cursor.stop() }

    private func displayID(_ s: NSScreen) -> CGDirectDisplayID {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    func rebuild() {
        let ids = Set(NSScreen.screens.map(displayID))
        for (id, w) in windows where !ids.contains(id) { w.0.orderOut(nil); windows[id] = nil }
        for s in NSScreen.screens {
            let id = displayID(s)
            if let (w, v) = windows[id] {
                if w.frame != s.frame { w.setFrame(s.frame, display: true) }
                v.frame = CGRect(origin: .zero, size: s.frame.size)
                continue
            }
            let w = NSWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false
            w.ignoresMouseEvents = true
            w.level = CursorUnderCorners.overlayLevel
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.isReleasedWhenClosed = false
            let v = CornerView(frame: CGRect(origin: .zero, size: s.frame.size))
            v.autoresizingMask = [.width, .height]
            w.contentView = v
            windows[id] = (w, v)
            w.setFrame(s.frame, display: true)
            w.orderFrontRegardless()
            LockScreenSupport.shared.show(w)
        }
        applySettings()
    }

    /// Which corners to round. External monitors are skipped (no black wedges at seams), and notched MacBooks only get
    /// the bottom two, because the hardware already rounds their top ones.
    static func corners(enabled: Bool, builtin: Bool, screenCount: Int, hasNotch: Bool) -> Set<Corner> {
        guard enabled, builtin || screenCount == 1 else { return [] }
        return hasNotch ? [.bottomLeft, .bottomRight] : Set(Corner.allCases)
    }

    private func corners(on s: NSScreen) -> Set<Corner> {
        Self.corners(enabled: settings.cornersEnabled, builtin: CGDisplayIsBuiltin(displayID(s)) != 0,
                     screenCount: NSScreen.screens.count, hasNotch: s.safeAreaInsets.top > 0)
    }

    func applySettings() {
        for (id, (w, v)) in windows {
            let screen = NSScreen.screens.first(where: { displayID($0) == id })
            v.radius = CGFloat(settings.cornerRadius)
            v.visibleCorners = screen.map { corners(on: $0) } ?? []
            w.sharingType = settings.hideFromSharing ? .none : .readOnly
            if settings.cornersEnabled { w.orderFrontRegardless() } else { w.orderOut(nil) }
        }
        cursor.settingsChanged()
    }

    /// The screens whose corners the cursor should slip under, with the corners to skip on each.
    private func cursorZones() -> [CursorUnderCorners.Zone] {
        guard settings.cursorUnderCorners else { return [] }
        return NSScreen.screens.compactMap { s in
            let drawn = corners(on: s)
            guard !drawn.isEmpty else { return nil }
            var skip = Set(Corner.allCases).subtracting(drawn)   // the cursor only hides under corners we actually draw
            // With the notch off, the top-right corner is what opens the menu: keep the real cursor visible there.
            if settings.menuCornerShowsCursor, !settings.notchEnabled, s.safeAreaInsets.top <= 0 { skip.insert(.topRight) }
            return CursorUnderCorners.Zone(frame: s.frame, radius: CGFloat(settings.cornerRadius), skip: skip)
        }
    }

    func windowView(for s: NSScreen) -> CornerView? { windows[displayID(s)]?.1 }

    // For state dumps / QA
    var windowFrames: [String] { windows.values.map { NSStringFromRect($0.0.frame) } }
}
