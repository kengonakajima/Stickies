import Foundation
import AppKit
import CoreGraphics

/// Monitors global user idle time and mouse proximity to the top-right sticky zone
/// without requiring Accessibility permissions.
@MainActor
final class VisibilityController {
    static let idleThresholdKey = "PostIt.IdleThresholdSeconds"
    static let autoHideEnabledKey = "PostIt.AutoHideEnabled"

    /// Seconds of inactivity before stickies reappear automatically.
    var idleThreshold: TimeInterval {
        didSet {
            UserDefaults.standard.set(idleThreshold, forKey: Self.idleThresholdKey)
            evaluate()
        }
    }

    /// Toggle for auto-hide behavior (when false, stickies stay always visible).
    var isAutoHideEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isAutoHideEnabled, forKey: Self.autoHideEnabledKey)
            evaluate()
        }
    }

    private(set) var isVisible: Bool = true
    private var peekUntil: Date = .distantPast
    private var timer: Timer?

    /// Narrow edge zone that triggers stickies to appear when currently hidden.
    var triggerZoneProvider: () -> CGRect
    /// Broader zone (notes + edge) that keeps stickies visible while interacting with them.
    var keepVisibleZoneProvider: () -> CGRect
    /// Called whenever visibility changes.
    var onVisibilityChanged: (Bool) -> Void

    init(
        triggerZoneProvider: @escaping () -> CGRect,
        keepVisibleZoneProvider: @escaping () -> CGRect,
        onVisibilityChanged: @escaping (Bool) -> Void
    ) {
        let savedThreshold = UserDefaults.standard.double(forKey: Self.idleThresholdKey)
        self.idleThreshold = savedThreshold > 0 ? savedThreshold : 180.0

        if UserDefaults.standard.object(forKey: Self.autoHideEnabledKey) != nil {
            self.isAutoHideEnabled = UserDefaults.standard.bool(forKey: Self.autoHideEnabledKey)
        } else {
            self.isAutoHideEnabled = true
        }

        self.triggerZoneProvider = triggerZoneProvider
        self.keepVisibleZoneProvider = keepVisibleZoneProvider
        self.onVisibilityChanged = onVisibilityChanged
    }

    func start() {
        stop()
        // Peek briefly on launch so the user immediately sees the stickies
        triggerPeek(duration: 3.0)
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.evaluate()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Temporarily show stickies (e.g. when an agent adds/edits a note or on app launch).
    func triggerPeek(duration: TimeInterval = 3.0) {
        peekUntil = max(peekUntil, Date().addingTimeInterval(duration))
        evaluate()
    }

    func evaluate() {
        let shouldShow = computeShouldShow()
        if shouldShow != isVisible {
            isVisible = shouldShow
            onVisibilityChanged(shouldShow)
        }
    }

    private func computeShouldShow() -> Bool {
        if !isAutoHideEnabled {
            return true
        }
        // Keep visible while editing a sticky note or interacting with PostIt menus
        if NSApp.isActive {
            return true
        }
        // Keep visible briefly after external/agent changes or launch
        if Date() < peekUntil {
            return true
        }
        // Hysteresis: require tight right-edge (20px) to reveal, then keep visible while cursor is over stickies
        let mouse = NSEvent.mouseLocation
        let activeZone = isVisible ? keepVisibleZoneProvider() : triggerZoneProvider()
        if activeZone.contains(mouse) {
            return true
        }
        // Reappear when user has been idle for `idleThreshold` seconds (kCGAnyInputEventType = ~0)
        let anyInput = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: anyInput
        )
        if idle >= idleThreshold {
            return true
        }
        return false
    }
}
