import CoreGraphics
import Foundation

public struct ScreenFrameInfo: Sendable, Equatable {
    public let frame: CGRect
    public let visibleFrame: CGRect

    public init(frame: CGRect, visibleFrame: CGRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// AXUIElement 返回以主屏幕左上角为原点的坐标，AppKit 窗口则以主屏幕左下角为原点。
public enum ScreenGeometry {
    public static func cocoaRectFromAX(
        axRect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        let cocoaY = primaryScreenHeight - axRect.origin.y - axRect.size.height
        return CGRect(x: axRect.origin.x, y: cocoaY, width: axRect.size.width, height: axRect.size.height)
    }

    /// 将浮窗放在选区正下方（空间不足时翻转到上方），并钳制在对应屏幕可见区内。
    public static func computePanelOrigin(
        anchorRect: CGRect?,
        mouseLocation: CGPoint,
        panelSize: CGSize,
        screens: [ScreenFrameInfo],
        margin: CGFloat = 10
    ) -> CGPoint {
        let targetPoint = anchorRect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? mouseLocation
        let activeScreen = screens.first { $0.frame.contains(targetPoint) } ?? screens.first
        let bounds = activeScreen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        var originX: CGFloat
        var originY: CGFloat

        if let anchor = anchorRect {
            originX = anchor.minX
            originY = anchor.minY - panelSize.height - 8
            if originY < bounds.minY + margin {
                let aboveY = anchor.maxY + 8
                if aboveY + panelSize.height <= bounds.maxY - margin {
                    originY = aboveY
                }
            }
        } else {
            originX = mouseLocation.x - panelSize.width / 2
            originY = mouseLocation.y - panelSize.height - 16
            if originY < bounds.minY + margin {
                originY = mouseLocation.y + 16
            }
        }

        let maxX = max(bounds.minX + margin, bounds.maxX - panelSize.width - margin)
        let maxY = max(bounds.minY + margin, bounds.maxY - panelSize.height - margin)
        originX = min(max(originX, bounds.minX + margin), maxX)
        originY = min(max(originY, bounds.minY + margin), maxY)

        return CGPoint(x: round(originX), y: round(originY))
    }
}
