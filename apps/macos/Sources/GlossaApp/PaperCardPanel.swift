import AppKit
import GlossaCore
import SwiftUI

/// 放在卡片背景层（按钮与可选中文字之下），保证非激活 NSPanel 从空白区拖动时立刻跟手。
public struct WindowDragSurface: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        WindowDragNSView()
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class WindowDragNSView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

private final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }
}

/// 不抢焦点的 Paper Card 浮窗：
/// 配置 fullScreenAuxiliary + canJoinAllSpaces 防止在全屏 PDF / IDE 触发时被强制切回桌面 Space。
@MainActor
public final class PaperCardPanelController {
    private var panel: NonActivatingPanel?
    private var clickOutsideMonitor: Any?
    private var appSwitchObserver: Any?
    public var onDismiss: (() -> Void)?

    public init() {}

    public var isVisible: Bool {
        panel?.isVisible ?? false
    }

    public func show(
        contentView: some View,
        anchorRect: CGRect?,
        preferredWidth: CGFloat = 460,
        opacity: Double = 1.0
    ) {
        dismiss(notify: panel != nil)

        let hosting = DraggableHostingView(rootView: contentView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        let fittingSize = hosting.fittingSize
        let panelSize = CGSize(
            width: max(preferredWidth, min(fittingSize.width, 540)),
            height: max(150, min(fittingSize.height, 720))
        )

        let screenInfos = NSScreen.screens.map {
            ScreenFrameInfo(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        let mouseLocation = NSEvent.mouseLocation
        let origin = ScreenGeometry.computePanelOrigin(
            anchorRect: anchorRect,
            mouseLocation: mouseLocation,
            panelSize: panelSize,
            screens: screenInfos
        )

        let p = NonActivatingPanel(
            contentRect: CGRect(origin: origin, size: panelSize),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .popUpMenu
        p.appearance = NSAppearance(named: .aqua)
        p.backgroundColor = .clear
        p.isOpaque = false
        p.alphaValue = CGFloat(min(1.0, max(0.78, opacity)))
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.isMovable = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        hosting.frame = CGRect(origin: .zero, size: panelSize)
        p.contentView = hosting
        p.orderFrontRegardless()

        self.panel = p
        installDismissMonitors()
    }

    public func resizeToFit(anchorRect: CGRect?, preferredWidth: CGFloat = 460) {
        guard let panel, let contentView = panel.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let fittingSize = contentView.fittingSize
        let newSize = CGSize(
            width: max(preferredWidth, min(fittingSize.width, 540)),
            height: max(150, min(fittingSize.height, 720))
        )
        let oldFrame = panel.frame
        // 保持浮窗顶部锚点不动，只向下撑开或收起高度，防止上方原文在视觉上跳动。
        let topY = oldFrame.maxY
        var newOrigin = CGPoint(x: oldFrame.origin.x, y: topY - newSize.height)

        let activeScreen = NSScreen.screens.first { $0.frame.contains(oldFrame.origin) } ?? NSScreen.main
        if let visible = activeScreen?.visibleFrame {
            if newOrigin.y < visible.minY + 10 {
                newOrigin.y = visible.minY + 10
            }
            if newOrigin.x + newSize.width > visible.maxX - 10 {
                newOrigin.x = visible.maxX - newSize.width - 10
            }
        }
        panel.setFrame(CGRect(origin: newOrigin, size: newSize), display: true, animate: true)
    }

    public func setOpacity(_ opacity: Double) {
        panel?.alphaValue = CGFloat(min(1.0, max(0.78, opacity)))
    }

    public func dismiss(notify: Bool = true) {
        removeMonitors()
        if let panel {
            panel.orderOut(nil)
            self.panel = nil
        }
        if notify {
            onDismiss?()
        }
    }

    private func installDismissMonitors() {
        clickOutsideMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                let clickPt = NSEvent.mouseLocation
                if !panel.frame.contains(clickPt) {
                    self.dismiss()
                }
            }
        }

        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.dismiss()
            }
        }
    }

    private func removeMonitors() {
        if let clickOutsideMonitor {
            NSEvent.removeMonitor(clickOutsideMonitor)
            self.clickOutsideMonitor = nil
        }
        if let appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver)
            self.appSwitchObserver = nil
        }
    }
}

private final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
