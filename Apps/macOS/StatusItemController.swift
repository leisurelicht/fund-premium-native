import AppKit
import FundCore
import SwiftUI

/// 持有状态栏图标与弹窗，并把弹窗的开关映射为数据层的启停。
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private static let contentWidth: CGFloat = 400
    private static let preferredHeight: CGFloat = 680
    /// 为弹窗箭头与屏幕边缘预留的高度。
    private static let screenMargin: CGFloat = 32

    private let model = FundAppModel()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private var eventMonitors: [Any] = []
    /// 关闭动画约半秒，期间 `isShown` 仍为 true，需要单独记录。
    private var isClosing = false
    /// 关闭动画期间又要求打开，等动画结束后再打开。
    private var reopensAfterClose = false
    /// 打开后立即刷新当前详情（列表在打开时总会刷新）。
    private var refreshesDetailOnOpen = false
    /// 弹窗因点击外部、切换 App 等原因关闭的时刻；由图标或键盘主动关闭时为 nil。
    private var dismissedAt: TimeInterval?

    override init() {
        super.init()
        configureStatusItem()
        configurePopover()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: "涨了吗")
        image?.isTemplate = true
        button.image = image
        button.toolTip = "涨了吗"
        button.setAccessibilityLabel("涨了吗")
        button.target = self
        button.action = #selector(statusItemClicked)
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.delegate = self
        let controller = NSHostingController(rootView: PopoverRootView(model: model))
        // 尺寸由 popover.contentSize 决定，数据刷新不会让弹窗跳动。
        controller.sizingOptions = []
        popover.contentViewController = controller
    }

    // MARK: 点击

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else if let dismissedAt, ProcessInfo.processInfo.systemUptime - dismissedAt < 0.4 {
            // 按下鼠标时弹窗可能已自行关闭，抬起时不应立刻重新打开。
            self.dismissedAt = nil
        } else if isClosing {
            reopensAfterClose.toggle()
        } else if popover.isShown {
            closeByUser()
        } else {
            showPopover()
        }
    }

    private func showMenu() {
        closeByUser()
        let menu = NSMenu()
        for (title, action, key) in [
            ("打开并刷新", #selector(openAndRefresh), "r"),
            ("退出涨了吗", #selector(quit), "q"),
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        // 临时挂上菜单再触发一次点击，由系统负责定位与高亮。
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openAndRefresh() {
        refreshesDetailOnOpen = true
        showPopover()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: 弹窗

    private func showPopover() {
        if isClosing {
            reopensAfterClose = true
            return
        }
        guard !popover.isShown, let button = statusItem.button else { return }
        let available = (button.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? Self.preferredHeight
        popover.contentSize = NSSize(
            width: Self.contentWidth,
            height: min(Self.preferredHeight, available - Self.screenMargin)
        )
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// 因点击外部或切换 App 而关闭。
    func closePopover() {
        reopensAfterClose = false
        if popover.isShown, !isClosing { popover.performClose(nil) }
    }

    /// 由图标或键盘主动关闭，之后的点击可以立即重新打开。
    private func closeByUser() {
        closePopover()
        dismissedAt = nil
    }

    func popoverWillShow(_ notification: Notification) {
        dismissedAt = nil
        model.setActive(true)
        installEventMonitors()
        if refreshesDetailOnOpen, let detail = model.path.last.flatMap({ model.detail(for: $0) }) {
            Task { await detail.refresh() }
        }
        refreshesDetailOnOpen = false
    }

    func popoverWillClose(_ notification: Notification) {
        isClosing = true
        dismissedAt = ProcessInfo.processInfo.systemUptime
    }

    func popoverDidClose(_ notification: Notification) {
        isClosing = false
        model.setActive(false)
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors = []
        if reopensAfterClose {
            reopensAfterClose = false
            showPopover()
        }
    }

    /// Esc 关闭，⌘Q 退出（列表与详情中都有效）；
    /// 另外监听其他 App 中的点击，避免本 App 未能激活时弹窗滞留。
    private func installEventMonitors() {
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if event.keyCode == 53 {
                self?.closeByUser()
                return nil
            }
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "q" {
                self?.quit()
                return nil
            }
            return event
        }
        let outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePopover()
        }
        eventMonitors = [keys, outsideClick].compactMap { $0 }
    }
}
