import AppKit
import QuartzCore
import SwiftUI
import CodexUsageCore

@MainActor
final class UsagePanelController {
    private let store: UsageStore
    private var panel: NSPanel?
    private var expanded = false
    private var trackingTimer: Timer?

    /// Fallback until SwiftUI reports intrinsic compact size.
    private var compactIntrinsic = CGSize(width: 524, height: 112)
    private let panelWidth: CGFloat = 524
    private let compactPadding = CGSize(width: 0, height: 2)

    /// Desktop-widget layer: above desktop icons, below every normal window.
    /// +1 keeps Finder icons from covering the panel; still far below app windows.
    private static let desktopLayer = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    init(store: UsageStore) {
        self.store = store
    }

    func showCompact() {
        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(origin: .zero, size: compactIntrinsic),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = Self.desktopLayer
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = true

            let root = UsageRootView(store: store, controller: self)
            let hosting = NSHostingView(rootView: root)
            hosting.frame = panel.contentView?.bounds ?? .zero
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            self.panel = panel
        }
        setExpanded(false, animated: false)
        panel?.orderFrontRegardless()
        store.isUsageVisible = true
        startHoverMonitor()
    }

    /// ⌘D — raise the panel above every window (statusBar level).
    /// Changing the level of a desktop-layer window makes macOS remap its frame
    /// (it can jump to the screen origin), so the frame is re-applied afterwards.
    func summon() {
        guard let panel else { return }
        panel.level = .statusBar
        applyFrame(size: currentSize(), animated: false)
        panel.orderFrontRegardless()
        store.isUsageVisible = true
    }

    /// ⌘D again — drop the panel back to the desktop layer, visible only when the
    /// desktop is shown (F11 / 显示桌面), behind all normal windows.
    func sendToBack() {
        guard let panel else { return }
        panel.level = Self.desktopLayer
        applyFrame(size: currentSize(), animated: false)
        panel.orderFrontRegardless()
    }

    /// Toggle between summoned-on-top and living-on-the-desktop-layer.
    func summonOrSendBack() {
        if panel?.level == .statusBar {
            sendToBack()
        } else {
            summon()
        }
    }

    private func currentSize() -> CGSize {
        sizeForCurrentMode(rowCount: store.overviewRowCount)
    }

    func expand() {
        setExpanded(true, animated: true)
    }

    func collapse() {
        setExpanded(false, animated: true)
    }

    func toggle() {
        setExpanded(!expanded, animated: true)
    }

    /// Called from SwiftUI when compact content size changes — kills the right-side empty gap.
    func reportCompactSize(_ size: CGSize) {
        let next = CGSize(
            width: ceil(size.width) + compactPadding.width,
            height: ceil(size.height) + compactPadding.height
        )
        guard next.width > 40, next.height > 30 else { return }
        let changed = abs(next.width - compactIntrinsic.width) > 1
            || abs(next.height - compactIntrinsic.height) > 1
        compactIntrinsic = next
        if !expanded, changed {
            applyFrame(size: next, animated: false)
        }
    }

    /// Recompute panel frame when overview row count changes (sources / models).
    func relayout(rowCount: Int, animated: Bool = true) {
        applyFrame(size: sizeForCurrentMode(rowCount: rowCount), animated: animated)
    }

    private func sizeForCurrentMode(rowCount: Int) -> CGSize {
        if expanded {
            return CGSize(width: panelWidth, height: expandedHeight(rowCount: rowCount))
        }
        return compactIntrinsic
    }

    /// Expanded height grows with overview rows; chart + tasks stay fixed.
    private func expandedHeight(rowCount: Int) -> CGFloat {
        let count = max(1, rowCount)
        // Overview: header + model rows (~44pt 入/出/命中) + padding; controls are overlaid.
        let overview: CGFloat = 40 + CGFloat(count) * 44
        let chart: CGFloat = 210
        let tasks: CGFloat = 110
        let spacing: CGFloat = 6 * 2 + 6 * 2 // VStack spacing + outer padding
        return ceil(overview + chart + tasks + spacing + 8)
    }

    private func setExpanded(_ value: Bool, animated: Bool) {
        expanded = value
        store.isExpanded = value
        let size = sizeForCurrentMode(rowCount: store.overviewRowCount)
        applyFrame(size: size, animated: animated)
    }

    private func applyFrame(size: CGSize, animated: Bool) {
        guard let panel, let screen = positioningScreen() else { return }
        let frame = panelFrame(on: screen, size: size)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    /// Screen for positioning: prefer the one under the mouse (a summon should
    /// land where the user is looking), fall back to the main screen.
    private func positioningScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    /// Pin to the top-right of the *visible* frame so the system menu bar
    /// (and the Dock) never cover the panel — `screen.frame` includes the
    /// menu-bar strip, which sits above the desktop layer and clips the island.
    private func panelFrame(on screen: NSScreen, size: CGSize) -> NSRect {
        let visible = screen.visibleFrame
        let topGap: CGFloat = 4
        let sideGap: CGFloat = 8
        let x = visible.maxX - size.width - sideGap
        let minX = visible.minX + sideGap
        let maxX = visible.maxX - size.width - sideGap
        let clampedX = maxX >= minX ? min(max(x, minX), maxX) : visible.minX + sideGap
        // Always hang from visible.maxY so a tall expanded panel overflows
        // toward the Dock, never back under the menu bar.
        let y = visible.maxY - size.height - topGap
        return NSRect(x: clampedX, y: y, width: size.width, height: size.height)
    }

    private func startHoverMonitor() {
        trackingTimer?.invalidate()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateHoverState()
            }
        }
    }

    private func updateHoverState() {
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let padded = panel.frame.insetBy(dx: -6, dy: -8)
        let inside = padded.contains(mouse)
        if inside, !expanded {
            setExpanded(true, animated: true)
        } else if !inside, expanded {
            setExpanded(false, animated: true)
        }
    }
}

struct UsageRootView: View {
    @ObservedObject var store: UsageStore
    let controller: UsagePanelController

    var body: some View {
        ZStack {
            UsageBackground()
            if store.isExpanded {
                ExpandedUsageView(store: store)
            } else {
                CompactUsageView(store: store)
                    .fixedSize()
                    .background(
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { controller.reportCompactSize(geo.size) }
                                .onChange(of: geo.size) { _, newSize in
                                    controller.reportCompactSize(newSize)
                                }
                        }
                    )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(UsageTheme.gold.opacity(0.22), lineWidth: 0.7)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { controller.toggle() }
        .environment(\.colorScheme, .dark)
        .onChange(of: store.enabledSources) { _, _ in
            controller.relayout(rowCount: store.overviewRowCount, animated: true)
        }
        .onChange(of: store.overviewRowCount) { _, count in
            controller.relayout(rowCount: count, animated: true)
        }
    }
}

struct UsageBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.black.opacity(0.42))
            .overlay(
                LinearGradient(
                    colors: [
                        UsageTheme.lacquerDeep.opacity(0.35),
                        UsageTheme.lacquerMid.opacity(0.22),
                        Color.black.opacity(0.20),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }
}
