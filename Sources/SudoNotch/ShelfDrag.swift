import AppKit
import SwiftUI

/// Drags a parked file out of the shelf. SwiftUI's `onDrag` never says how a drag ended, so this is AppKit:
/// once another window has taken the file, `onTaken` runs and the file leaves the shelf.
struct ShelfDragHandle: NSViewRepresentable {
    let url: URL
    let onTaken: () -> Void

    func makeNSView(context: Context) -> ShelfDragView { ShelfDragView() }
    func updateNSView(_ view: ShelfDragView, context: Context) {
        view.url = url
        view.onTaken = onTaken
    }
}

final class ShelfDragView: NSView {
    var url: URL?
    var onTaken: (() -> Void)?
    private var down: NSEvent?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { down = event }
    override func mouseUp(with event: NSEvent) { down = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let start = down, let url, let onTaken else { return }
        let a = start.locationInWindow, b = event.locationInWindow
        guard hypot(a.x - b.x, a.y - b.y) > 3 else { return }
        down = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let p = convert(a, from: nil)
        item.setDraggingFrame(CGRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44),
                              contents: NSWorkspace.shared.icon(forFile: url.path))
        // A new source per drag: it has to outlive this view, which goes away if the notch closes mid-drag.
        let source = ShelfDragSource(onTaken: onTaken)
        ShelfDragSource.current = source
        beginDraggingSession(with: [item], event: start, source: source)
    }
}

final class ShelfDragSource: NSObject, NSDraggingSource {
    static var current: ShelfDragSource?
    private let onTaken: () -> Void

    init(onTaken: @escaping () -> Void) { self.onTaken = onTaken }

    /// No `.move` or `.delete`: dragging out must never move or bin the original file.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .link]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let notch = AppDelegate.shared?.notch
        let onNotch = notch.map { $0.model.isExpanded && $0.currentShapeRect.contains(screenPoint) } ?? false
        if Self.wasTaken(operation: operation, droppedOnNotch: onNotch) { onTaken() }
        if Self.current === self { Self.current = nil }
    }

    /// Cancelled drags and drops back onto the notch keep the file parked.
    static func wasTaken(operation: NSDragOperation, droppedOnNotch: Bool) -> Bool {
        !operation.isEmpty && !droppedOnNotch
    }
}
