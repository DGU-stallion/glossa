import CoreGraphics
import Testing
@testable import GlossaCore

@Suite("ScreenGeometry 坐标系转换与多屏钳制")
struct ScreenGeometryTests {
    @Test("将主屏左上角原点的 AX 选区坐标正确转换为 AppKit 左下角坐标")
    func convertsAXRectToCocoaCoordinates() {
        let axRect = CGRect(x: 200, y: 100, width: 120, height: 24)
        let cocoa = ScreenGeometry.cocoaRectFromAX(axRect: axRect, primaryScreenHeight: 900)
        #expect(cocoa == CGRect(x: 200, y: 776, width: 120, height: 24))
    }

    @Test("浮窗靠近屏幕底部时自动向上翻转并保持在可见区域内")
    func flipsAboveAnchorWhenNearBottomEdge() {
        let screens = [
            ScreenFrameInfo(
                frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 830)
            )
        ]
        let nearBottomAnchor = CGRect(x: 300, y: 60, width: 180, height: 22)
        let origin = ScreenGeometry.computePanelOrigin(
            anchorRect: nearBottomAnchor,
            mouseLocation: CGPoint(x: 350, y: 70),
            panelSize: CGSize(width: 460, height: 240),
            screens: screens
        )
        #expect(origin.y >= 90)
        #expect(origin.x == 300)
    }

    @Test("多显示器场景下浮窗定位到鼠标或选区所在的副屏且不溢出右边界")
    func clampsInsideSecondaryMonitor() {
        let screens = [
            ScreenFrameInfo(
                frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875)
            ),
            ScreenFrameInfo(
                frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1055)
            )
        ]
        let nearRightEdge = CGRect(x: 3250, y: 500, width: 90, height: 20)
        let origin = ScreenGeometry.computePanelOrigin(
            anchorRect: nearRightEdge,
            mouseLocation: CGPoint(x: 3280, y: 510),
            panelSize: CGSize(width: 460, height: 200),
            screens: screens
        )
        #expect(origin.x + 460 <= 3360 - 10)
        #expect(origin.x >= 1450)
    }
}
