import SwiftUI
import AppKit

/// Renders the corner menu at several points of its open animation, for both styles, into one image.
@MainActor func renderCornerFrames(to path: String) {
    let steps: [CGFloat] = [0.1, 0.25, 0.4, 0.55, 0.75, 1.0]
    let size = CGSize(width: 600, height: 230)
    let cell = CGSize(width: 330, height: 190)
    let sheet = NSImage(size: CGSize(width: cell.width * CGFloat(steps.count), height: cell.height * 2))
    sheet.lockFocus()
    NSColor(white: 0.9, alpha: 1).setFill()
    NSRect(origin: .zero, size: sheet.size).fill()
    for (row, style) in [CornerStyle.genie, .slide].enumerated() {
        for (col, p) in steps.enumerated() {
            let view = ZStack(alignment: .top) {
                NotchShape(topRadius: 14, bottomRadius: 28, flushRight: true).fill(Color.black)
                VStack(spacing: 8) {
                    HStack(spacing: 14) { ForEach(0..<5, id: \.self) { _ in Circle().fill(Color.white.opacity(0.6)).frame(width: 14, height: 14) }; Spacer() }
                    HStack(spacing: 10) { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.14)) } }
                }
                .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 16)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(NotchShape(topRadius: 14, bottomRadius: 28, flushRight: true))
            .modifier(CornerReveal(progress: p, style: style))
            .frame(width: size.width + 40, height: size.height + 20, alignment: .topTrailing)
            .scaleEffect(0.5, anchor: .topTrailing)
            .frame(width: cell.width, height: cell.height, alignment: .topTrailing)
            .clipped()
            let r = ImageRenderer(content: view)
            r.scale = 1
            if let img = r.nsImage {
                img.draw(in: NSRect(x: CGFloat(col) * cell.width, y: sheet.size.height - CGFloat(row + 1) * cell.height, width: cell.width, height: cell.height))
            }
        }
    }
    sheet.unlockFocus()
    if let tiff = sheet.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
