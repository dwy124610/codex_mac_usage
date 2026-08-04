import AppKit
import QuartzCore
import SwiftUI
import CodexIslandCore

@MainActor
final class NotchController {
    private let store: IslandStore
    private var panel: NSPanel?
    private var expanded = false
    private var trackingTimer: Timer?

    /// Fallback until SwiftUI reports intrinsic compact size.
    private var compactIntrinsic = CGSize(width: 480, height: 92)
    private let panelWidth: CGFloat = 480
    private let compactPadding = CGSize(width: 0, height: 2)

    init(store: IslandStore) {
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
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.hidesOnDeactivate = false
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = true

            let root = IslandRootView(store: store, controller: self)
            let hosting = NSHostingView(rootView: root)
            hosting.frame = panel.contentView?.bounds ?? .zero
            hosting.autoresizingMask = [.width, .height]
            panel.contentView = hosting
            self.panel = panel
        }
        setExpanded(false, animated: false)
        panel?.orderFrontRegardless()
        store.isIslandVisible = true
        startHoverMonitor()
    }

    func toggleVisibility() {
        guard let panel else {
            showCompact()
            return
        }
        if panel.isVisible {
            panel.orderOut(nil)
            store.isIslandVisible = false
            trackingTimer?.invalidate()
            trackingTimer = nil
            expanded = false
            store.isExpanded = false
        } else {
            setExpanded(false, animated: false)
            panel.orderFrontRegardless()
            store.isIslandVisible = true
            startHoverMonitor()
        }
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
        // Overview: control row + header + rows + padding ≈ matches UsageOverviewView layout.
        // Model rows use ~36pt (入/出/命中); keep a little headroom.
        let overview: CGFloat = 74 + CGFloat(count) * 36
        let chart: CGFloat = 210
        let tasks: CGFloat = 102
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
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = notchFrame(on: screen, size: size)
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

    private func notchFrame(on screen: NSScreen, size: CGSize) -> NSRect {
        let visible = screen.visibleFrame
        let full = screen.frame
        let topY = full.maxY - size.height - 1
        let x = visible.maxX - size.width - 8
        let clampedX = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        return NSRect(x: clampedX, y: topY, width: size.width, height: size.height)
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

struct IslandRootView: View {
    @ObservedObject var store: IslandStore
    let controller: NotchController

    var body: some View {
        ZStack {
            IslandBackground()
            if store.isExpanded {
                ExpandedIslandView(store: store)
            } else {
                CompactIslandView(store: store)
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
                .stroke(IslandTheme.gold.opacity(0.22), lineWidth: 0.7)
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

struct IslandBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.black.opacity(0.42))
            .overlay(
                LinearGradient(
                    colors: [
                        IslandTheme.lacquerDeep.opacity(0.35),
                        IslandTheme.lacquerMid.opacity(0.22),
                        Color.black.opacity(0.20),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }
}
