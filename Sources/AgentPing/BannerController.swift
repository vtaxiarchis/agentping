import AppKit
import AgentPingCore
import SwiftUI

/// Mutable state observed by the banner view.
final class BannerState: ObservableObject {
    @Published var alert: PendingAlert
    @Published var extraCount: Int
    @Published var progress: Double
    @Published var isPaused: Bool

    init(alert: PendingAlert, extraCount: Int = 0, progress: Double = 1, isPaused: Bool = false) {
        self.alert = alert
        self.extraCount = extraCount
        self.progress = progress
        self.isPaused = isPaused
    }
}

/// Shows a single floating, non-activating banner. New alerts while one is on
/// screen are grouped into a "+N more" pill instead of queueing, the timer
/// pauses while the pointer hovers, and a thin countdown bar runs across the
/// bottom.
final class BannerController {
    var actionHandler: ((PendingAlert, BannerAction) -> Void)?

    private var panel: NSPanel?
    private var hosting: NSHostingView<BannerView>?
    private var state: BannerState?

    private var countdownTimer: Timer?
    private var remaining: TimeInterval = 0
    private var total: TimeInterval = 0
    private var lastTick: Date?
    private var hoverPaused = false

    private let width: CGFloat = 440

    func show(_ alert: PendingAlert, seconds: Double = 10) {
        assert(Thread.isMainThread)

        if panel != nil, let state {
            state.alert = alert
            state.extraCount += 1
            Log.write("banner grouped: +\(alert.source) (\(state.extraCount + 1) pending)")
            startCountdown(seconds: seconds)
            relayout(afterLayout: true)
            return
        }
        present(alert, seconds: seconds)
    }

    // MARK: - Presentation

    private func present(_ alert: PendingAlert, seconds: Double) {
        let state = BannerState(alert: alert)
        self.state = state

        let hosting = NSHostingView(rootView: BannerView(
            state: state,
            onFocus: { [weak self] in self?.focusCurrent() },
            onDismiss: { [weak self] in self?.dismissCurrent() },
            onHover: { [weak self] inside in self?.setHover(inside) }
        ))
        self.hosting = hosting

        let size = measure(hosting)
        hosting.frame = NSRect(origin: .zero, size: size)

        guard let screen = screenUnderMouse() else { return }
        let visible = screen.visibleFrame
        let end = NSRect(
            x: visible.maxX - size.width - 18,
            y: visible.maxY - size.height - 12,
            width: size.width,
            height: size.height
        )
        let start = end.offsetBy(dx: 0, dy: 16)

        let panel = NSPanel(
            contentRect: start,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false

        // Native macOS vibrancy: a blurred, translucent material that shows
        // what's behind the banner, like the system HUD/notifications.
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 18
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]
        effect.addSubview(hosting)

        panel.alphaValue = 0
        panel.setFrame(start, display: true)
        panel.orderFrontRegardless()
        self.panel = panel

        animateIn(panel: panel, to: end)
        startCountdown(seconds: seconds)
        Log.write("banner shown: \(alert.kind.rawValue) \(alert.source) — \(alert.title)")
    }

    private func measure(_ hosting: NSHostingView<BannerView>) -> NSSize {
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: 120)
        hosting.layoutSubtreeIfNeeded()
        let height = max(84, ceil(hosting.fittingSize.height))
        return NSSize(width: width, height: height)
    }

    private func relayout(afterLayout: Bool = false) {
        guard let panel, let hosting else { return }

        let update = {
            let size = self.measure(hosting)
            hosting.frame = NSRect(origin: .zero, size: size)
            guard let screen = self.screenUnderMouse() else { return }
            let visible = screen.visibleFrame
            let end = NSRect(
                x: visible.maxX - size.width - 18,
                y: visible.maxY - size.height - 12,
                width: size.width,
                height: size.height
            )
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(end, display: true)
            }
        }

        if afterLayout {
            DispatchQueue.main.async(execute: update)
        } else {
            update()
        }
    }

    private func screenUnderMouse() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func animateIn(panel: NSPanel, to end: NSRect) {
        // Slide up and overshoot slightly, then settle — a snappy spring feel.
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(end.offsetBy(dx: 0, dy: -3), display: true)
        }, completionHandler: {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.09
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().setFrame(end, display: true)
            }
        })
    }

    // MARK: - Countdown

    private func startCountdown(seconds: Double) {
        total = seconds
        remaining = seconds
        state?.progress = 1
        lastTick = Date()
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        guard let lastTick else { return }
        let now = Date()
        let delta = now.timeIntervalSince(lastTick)
        self.lastTick = now
        remaining -= delta

        if remaining <= 0 {
            remaining = 0
            state?.progress = 0
            countdownTimer?.invalidate()
            countdownTimer = nil
            dismissCurrent()
        } else {
            state?.progress = remaining / total
        }
    }

    private func setHover(_ inside: Bool) {
        guard panel != nil else { return }
        if inside {
            guard !hoverPaused else { return }
            hoverPaused = true
            countdownTimer?.invalidate()
            countdownTimer = nil
            lastTick = nil
        } else if hoverPaused {
            hoverPaused = false
            lastTick = Date()
            countdownTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                self?.tick()
            }
        }
        state?.isPaused = hoverPaused
    }

    // MARK: - Actions

    private func focusCurrent() {
        guard let state else { return }
        actionHandler?(state.alert, .focus)
        dismissCurrent()
    }

    func dismissCurrent() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        guard let panel else { return }
        self.panel = nil

        let dismissedState = state
        let dismissedHosting = hosting

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(panel.frame.offsetBy(dx: 0, dy: 10), display: true)
        }, completionHandler: {
            panel.orderOut(nil)
            panel.close()
            // Only clear state that still belongs to this panel — a new banner
            // may have been presented while this one was fading out.
            if self.state === dismissedState { self.state = nil }
            if self.hosting === dismissedHosting { self.hosting = nil }
        })
    }
}
