import AppKit
import SwiftUI
import Combine

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the transparent panel that hosts the notch UI and drives hover / drag expansion.
final class NotchWindowController {
    static let windowSize = CGSize(width: 720, height: 340)
    static let hideCurve = Animation.timingCurve(0.5, 0, 0.75, 0, duration: 0.34)      // eases in: gathers speed as it tucks away
    static let revealSpring = Animation.spring(response: 0.5, dampingFraction: 0.82)
    static let cornerOpen = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let cornerClose = Animation.timingCurve(0.45, 0, 0.55, 1, duration: 0.42)
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.9)   // settles quickly with just a hint of overshoot

    let model: NotchModel
    let panel: NotchPanel
    private let settings = AppSettings.shared
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var menuOpen = false
    private var menuGraceUntil = Date.distantPast
    private var tick: Timer?
    private var bag = Set<AnyCancellable>()
    private var dragPasteboardCount = 0
    private let dragPasteboard = NSPasteboard(name: .drag)
    private var screenFrame: CGRect = .zero          // cached so mouse events don't walk NSScreen.screens
    private var fullscreenHidden = false
    private var lastMenuBar: CGFloat?

    /// The built-in display with the hardware notch if there is one, otherwise the primary screen.
    var screen: NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first ?? NSScreen.main
    }

    init(model: NotchModel) {
        self.model = model
        panel = NotchPanel(contentRect: CGRect(origin: .zero, size: Self.windowSize),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Must stay BELOW the system's drag level (500): macOS won't drop files into a window above it, they fall through
        // to whatever is behind. The lock screen doesn't need a higher level, it has its own space (LockScreenSupport).
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)) - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: NotchRootView(model: model))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: Self.windowSize)
        panel.contentView = host
    }

    func start() {
        reposition()
        applySettings()
        LockScreenSupport.shared.show(panel)
        LockScreenSupport.shared.onLockChange = { [weak self] locked in self?.setLocked(locked) }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] e in self?.handle(e) }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] e in self?.handle(e); return e }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.reposition() }
        // The drop-down lists hang outside the notch, so using one must not count as leaving it.
        for (name, open) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.menuTracking(open) }
        }
        settings.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.reposition(); self?.refreshFullscreen(force: true); self?.applySettings() }
        }.store(in: &bag)
        // Full-screen changes arrive as events (new Space / new frontmost app), so no fast polling is needed.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshFullscreen()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { self?.refreshFullscreen() }   // the full-screen animation takes a moment
            }
        }
        // Slow safety net only; the timer is allowed to coalesce with other wakeups.
        let t = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            guard let self else { return }
            // A drop onto our own panel can swallow the mouse-up; don't stay "dragging" forever.
            if model.isFileDragActive, NSEvent.pressedMouseButtons == 0 { model.isFileDragActive = false }
            if model.isExpanded || model.isFileDragActive { mouseChanged() }
            refreshFullscreen()
        }
        t.tolerance = 2
        tick = t
        refreshFullscreen(force: true)
    }

    // MARK: Geometry

    func baseNotchSize(for s: NSScreen) -> CGSize {
        if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
            // Cover the physical cut-out exactly, including the flared top corners (the shape has ears of ~8pt each side).
            return CGSize(width: s.frame.width - l.width - r.width + 2 * 9, height: s.safeAreaInsets.top)
        }
        // Line the fake notch up with the bottom edge of the menu bar.
        let bar = s.frame.maxY - s.visibleFrame.maxY
        if bar > 1 { lastMenuBar = min(bar, 60) }   // remember it, so the notch doesn't change height while a full-screen app hides the bar
        let menuBar = lastMenuBar ?? NSStatusBar.system.thickness
        return CGSize(width: settings.notchWidth, height: settings.matchMenuBar ? menuBar : settings.notchHeight)
    }

    func reposition() {
        guard let s = screen else { return }
        let base = baseNotchSize(for: s)
        if model.baseSize != base { model.baseSize = base }
        let f = s.frame, w = Self.windowSize
        screenFrame = f
        let frame = CGRect(x: model.cornerMode ? f.maxX - w.width : f.midX - w.width / 2, y: f.maxY - w.height, width: w.width, height: w.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    func shapeRect(_ size: CGSize) -> CGRect {
        let f = screenFrame
        return CGRect(x: model.cornerMode ? f.maxX - size.width : f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
    }

    /// What the mouse has to touch to open the notch: the notch itself, or (notch switched off) the top-right screen corner.
    private var openZone: CGRect {
        guard model.cornerMode else { return shapeRect(model.collapsedSize) }
        let f = screenFrame
        return CGRect(x: f.maxX - 18, y: f.maxY - 18, width: 18, height: 18)
    }

    var currentShapeRect: CGRect { shapeRect(model.currentSize) }

    /// Re-checks whether a full-screen app is up (a window-list query, so it only runs on events and a slow timer).
    func refreshFullscreen(force: Bool = false) {
        var now = false
        if settings.hideInFullscreen, let s = screen { now = Self.isFullScreen(on: s) }
        guard now != fullscreenHidden || force else { return }
        fullscreenHidden = now
        reposition()
        applySettings()
    }

    /// True while a full-screen app, video or game is covering the screen.
    /// Checks macOS's own full-screen flag, then falls back to "is there a normal window the size of the whole screen".
    static func isFullScreen(on s: NSScreen) -> Bool {
        if NSApp.currentSystemPresentationOptions.contains(.fullScreen) { return true }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let ours = ProcessInfo.processInfo.processIdentifier
        // CoreGraphics puts the origin at the top-left of the primary display; AppKit at the bottom-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? s.frame.height
        let f = s.frame
        let target = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ours,
                  ((w[kCGWindowAlpha as String] as? Double) ?? 1) > 0.01,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict) else { continue }
            if abs(b.minX - target.minX) < 2, abs(b.minY - target.minY) < 2,
               b.width >= target.width - 2, b.height >= target.height - 2 { return true }
        }
        return false
    }

    func applySettings() {
        let sharing: NSWindow.SharingType = settings.hideFromSharing ? .none : .readOnly
        if panel.sharingType != sharing { panel.sharingType = sharing }
        let corner = !settings.notchEnabled
        if model.cornerMode != corner {
            model.cornerMode = corner
            model.cornerShown = false
            if model.isExpanded { setExpanded(false) }
            model.isPinned = false
            reposition()   // the panel sits at the top centre normally, and flush with the top-right corner when the notch is off
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        // Notch off: nothing is drawn until the corner is touched, then the menu opens right there.
        let hide = corner ? !model.isExpanded : (fullscreenHidden && settings.hideInFullscreen && !model.isExpanded)
        if !debugHoldHide { setHidden(hide) }
    }

    var debugHoldHide = false   // test hook only: keeps the real full-screen detection from overriding a manual hide/reveal
    private var hideWork: DispatchWorkItem?

    /// Tucks the notch up into the top edge (slide + shrink + fade) when a full-screen app is in use, and drops it back down after.
    /// The panel only goes fully transparent once the tuck has finished, so nothing is drawn or clickable while it is away.
    func setHidden(_ hide: Bool) {
        hideWork?.cancel(); hideWork = nil
        if hide {
            if !model.isHidden { withAnimation(Self.hideCurve) { model.isHidden = true } }
            let w = DispatchWorkItem { [weak self] in if self?.model.isHidden == true { self?.panel.alphaValue = 0 } }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
        } else {
            if panel.alphaValue != 1 { panel.alphaValue = 1 }
            if model.isHidden { withAnimation(Self.revealSpring) { model.isHidden = false } }
        }
    }

    // MARK: Mouse

    func menuTracking(_ open: Bool) {
        menuOpen = open
        guard model.isExpanded else { return }
        cancelCollapse()
        if !open {
            // The cursor is usually still where the list was: leave a moment to move back before closing.
            menuGraceUntil = Date().addingTimeInterval(0.6)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in self?.mouseChanged() }
        }
    }

    private func hit(_ r: CGRect, _ p: CGPoint, pad: CGFloat) -> Bool {
        p.x >= r.minX - pad && p.x <= r.maxX + pad && p.y >= r.minY - pad && p.y <= r.maxY + pad
    }

    private func handle(_ e: NSEvent) {
        let drag = dragPasteboard
        switch e.type {
        case .leftMouseDown:
            dragPasteboardCount = drag.changeCount
        case .leftMouseDragged:
            if drag.changeCount != dragPasteboardCount,
               drag.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
                if !model.isFileDragActive { model.isFileDragActive = true }
            }
        case .leftMouseUp:
            if model.isFileDragActive {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.model.isFileDragActive = false }
            }
        default: break
        }
        // Fast exit: the cursor is nowhere near the notch and nothing is open, so there's nothing to decide.
        if !model.isExpanded, !model.isFileDragActive {
            let p = NSEvent.mouseLocation
            if p.y < screenFrame.maxY - 70 || (model.cornerMode ? p.x < screenFrame.maxX - 60 : abs(p.x - screenFrame.midX) > 340) {
                if expandWork != nil { cancelExpand() }
                return
            }
        }
        mouseChanged()
    }

    /// Lock screen: collapse, unpin and ignore the mouse so nothing interactive is exposed.
    func setLocked(_ locked: Bool) {
        guard model.isLocked != locked else { return }
        if locked {
            model.isPinned = false
            model.isFileDragActive = false
            setExpanded(false)
        }
        model.isLocked = locked
        panel.ignoresMouseEvents = true
    }

    func mouseChanged() {
        guard !model.isLocked else { panel.ignoresMouseEvents = true; return }
        guard (settings.notchEnabled && panel.alphaValue > 0) || model.cornerMode || model.isExpanded else {
            panel.ignoresMouseEvents = true
            return
        }
        let p = NSEvent.mouseLocation
        if model.isExpanded {
            let rect = currentShapeRect
            let inside = hit(rect, p, pad: 0)
            panel.ignoresMouseEvents = !inside
            if inside, !menuOpen { menuGraceUntil = .distantPast }   // back on the notch: from here it closes as quickly as usual
            if inside || hit(rect, p, pad: 8) || model.isPinned || model.isEditing || model.isFileDragActive
                || menuOpen || Date() < menuGraceUntil {
                cancelCollapse()
            } else {
                scheduleCollapse()
            }
        } else {
            panel.ignoresMouseEvents = true
            let near = openZone
            if model.isFileDragActive {
                if hit(near, p, pad: 50) { model.tab = .shelf; setExpanded(true) }
            } else if settings.hoverToOpen || model.cornerMode, hit(near, p, pad: model.cornerMode ? 0 : 2) {
                scheduleExpand()
            } else {
                cancelExpand()
            }
        }
    }

    private func scheduleExpand() {
        guard expandWork == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            self?.expandWork = nil
            guard let self, hit(openZone, NSEvent.mouseLocation, pad: model.cornerMode ? 0 : 2) else { return }
            setExpanded(true)
        }
        expandWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.hoverDelay, execute: w)
    }

    private func cancelExpand() { expandWork?.cancel(); expandWork = nil }

    private func scheduleCollapse() {
        guard collapseWork == nil else { return }
        let w = DispatchWorkItem { [weak self] in
            self?.collapseWork = nil
            guard let self, model.isExpanded, !model.isPinned, !model.isEditing, !model.isFileDragActive,
                  !menuOpen, Date() >= menuGraceUntil,
                  !hit(currentShapeRect, NSEvent.mouseLocation, pad: 8) else { return }
            setExpanded(false)
        }
        collapseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
    }

    private func cancelCollapse() { collapseWork?.cancel(); collapseWork = nil }

    func setExpanded(_ on: Bool) {
        guard model.isExpanded != on, !on || !model.isLocked else { return }
        cancelExpand(); cancelCollapse()
        if on {
            panel.alphaValue = 1
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else {
            model.isEditing = false
            panel.resignKey()
        }
        if model.cornerMode, on { setHidden(false); model.cornerShown = true }   // reveal the panel before the menu comes out of the corner
        withAnimation(model.cornerMode ? (on ? Self.cornerOpen : Self.cornerClose) : Self.spring) { model.isExpanded = on }
        panel.ignoresMouseEvents = !on
        if model.cornerMode, !on {
            // Once it has warped back into the corner, drop the content and make the panel invisible again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                guard let self, model.cornerMode, !model.isExpanded else { return }
                model.cornerShown = false
                setHidden(true)
            }
        }
    }

    func toggle() { setExpanded(!model.isExpanded) }
}
