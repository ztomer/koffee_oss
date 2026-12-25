import CoreGraphics

/// The window's sizes, in points, each worked out from its parts and stated once.
///
/// The height is the room under the toolbar: the views are laid out there, and SwiftUI adds the toolbar's
/// own height to it. A window with a full-size content view is as wide as its content, so the width is
/// both.
enum WindowGeometry {
    static let sidebar = (least: CGFloat(180), usual: CGFloat(200), most: CGFloat(250))
    static let inspector: CGFloat = 320

    /// The least room the section between them needs: at this width the banner keeps its sentence to two
    /// lines beside the tiles, and at this height the chart is still taller than its legend and figures.
    static let section = CGSize(width: 560, height: 500)

    /// The window gets no smaller, whatever is open in it: with the inspector closed or the sidebar hidden
    /// the section has more room, and opening them again never cuts it.
    static let smallest = CGSize(width: sidebar.most + section.width + inspector, height: section.height)

    static let atFirstStart = CGSize(width: 1300, height: 800)
}
