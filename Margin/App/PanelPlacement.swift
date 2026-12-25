import AppKit

/// Where the panel sat on one display. The origin is stored as a fraction of the free space, so it survives a
/// change of resolution.
struct PanelPlacement: Codable, Equatable {
    static let defaultSize = NSSize(width: 440, height: 540)
    static let minimumSize = NSSize(width: 340, height: 280)
    private static let margin: CGFloat = 20

    var width: CGFloat
    var height: CGFloat
    var horizontal: CGFloat
    var vertical: CGFloat

    init(frame: NSRect, in visible: NSRect) {
        width = frame.width
        height = frame.height
        horizontal = Self.fraction(frame.minX - visible.minX, of: visible.width - frame.width)
        vertical = Self.fraction(frame.minY - visible.minY, of: visible.height - frame.height)
    }

    private static func fraction(_ offset: CGFloat, of space: CGFloat) -> CGFloat {
        space > 0 ? min(max(offset / space, 0), 1) : 0
    }

    func frame(in visible: NSRect) -> NSRect {
        let size = NSSize(
            width: min(max(width, Self.minimumSize.width), visible.width),
            height: min(max(height, Self.minimumSize.height), visible.height)
        )
        return NSRect(
            x: (visible.minX + (visible.width - size.width) * horizontal).rounded(),
            y: (visible.minY + (visible.height - size.height) * vertical).rounded(),
            width: size.width,
            height: size.height
        )
    }

    static func initialFrame(in visible: NSRect) -> NSRect {
        let size = NSSize(
            width: min(defaultSize.width, visible.width), height: min(defaultSize.height, visible.height)
        )
        return NSRect(
            x: max(visible.minX, visible.maxX - size.width - margin),
            y: max(visible.minY, visible.maxY - size.height - margin),
            width: size.width,
            height: size.height
        )
    }
}

extension NSScreen {
    /// Identifies the display across reconnects, unlike its number.
    var stableID: String {
        let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else { return "\(number)" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    static var underPointer: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? main ?? screens.first
    }
}
