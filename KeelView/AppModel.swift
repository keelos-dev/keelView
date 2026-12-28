import Observation
import SwiftUI
import UIKit

/// The photo opened from the grid: the folder's photos and which one is shown.
struct ViewerState {
    var photos: [Photo]
    var index: Int
}

/// The app's state. Two layers: browsing (the main window) and the slideshow (a window above it).
/// The slideshow comes up after a while without touches and goes away on a tap, leaving the browser as it was.
@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let library = Library()

    var browsePath: [String] = []
    var viewer: ViewerState?
    var settingsOpen = false
    var pairOpen = false
    private(set) var slideshowOn = false
    /// Night: the slideshow layer is black and the screen as dark as it goes.
    private(set) var resting = false
    @ObservationIgnored private var brightnessBefore: CGFloat?

    @ObservationIgnored private var lastTouch = Date()
    @ObservationIgnored private var active = true
    @ObservationIgnored private var slideshowWindow: UIWindow?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastRescan = Date()

    init() {
        library.configure(settings.connection, shuffle: settings.shuffle)
        #if DEBUG
        if ProcessInfo.processInfo.environment["KV_SCREEN"] == "settings" { settingsOpen = true }
        // KV_PAIRCODE: the scanner comes up and takes this text as if it had been scanned (PairView).
        if ProcessInfo.processInfo.environment["KV_PAIRCODE"] != nil { pairOpen = true }
        #endif
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    /// Settings were changed.
    func apply() {
        let before = library.connection
        library.configure(settings.connection, shuffle: settings.shuffle)
        if before != settings.connection {
            browsePath = []
            viewer = nil
        }
        touched()
    }

    /// A code was scanned and the NAS accepted this device.
    func paired(_ conn: Connection) {
        settings.connection = conn
        apply()
    }

    func touched() {
        lastTouch = Date()
    }

    /// Seconds since a finger last touched or moved on the screen.
    var sinceTouch: TimeInterval { Date().timeIntervalSince(lastTouch) }

    func setActive(_ on: Bool) {
        active = on
        if !on { dim(false) } else if resting { dim(true) }
        UIApplication.shared.isIdleTimerDisabled = on  // a photo frame stays lit
        if on { touched() }
    }

    private func tick() {
        guard active else { return }
        // New photos on the share show up without anyone asking.
        // Every two minutes for an album of a few hundred photos, less often for a very big one.
        var every: TimeInterval = library.all.count <= 2000 ? 120 : 900
        #if DEBUG
        if let v = ProcessInfo.processInfo.environment["KV_RESCAN"].flatMap(Double.init) { every = v }
        #endif
        if Date().timeIntervalSince(lastRescan) > every {
            lastRescan = Date()
            library.rescan()
        }
        let night = settings.isNight()
        if slideshowOn, night != resting { setResting(night) }
        let idle = settings.idleSeconds
        guard idle > 0, !slideshowOn, !settingsOpen, !pairOpen, !library.playlist.items.isEmpty,
              Date().timeIntervalSince(lastTouch) >= Double(idle)
        else { return }
        startSlideshow()
    }

    func startSlideshow() {
        guard !slideshowOn, !library.playlist.items.isEmpty,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive })
                  ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        scene.windows.forEach { $0.endEditing(true) }
        slideshowOn = true
        resting = settings.isNight()
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .black
        window.rootViewController = SlideshowController(rootView: AnyView(SlideshowView().environment(self)))
        let spy = TouchSpy()
        spy.onTouch = { [weak self] in self?.touched() }
        window.addGestureRecognizer(spy)
        window.alpha = 0
        window.makeKeyAndVisible()
        slideshowWindow = window
        UIView.animate(withDuration: 0.8) { window.alpha = 1 }
        if resting { dim(true) }
    }

    private func setResting(_ on: Bool) {
        resting = on
        dim(on)
    }

    /// An app cannot switch the screen off: black and the lowest brightness is as dark as it gets.
    private func dim(_ on: Bool) {
        guard let screen = slideshowWindow?.windowScene?.screen else { return }
        if on {
            if brightnessBefore == nil { brightnessBefore = screen.brightness }
            screen.brightness = 0
        } else if let before = brightnessBefore {
            screen.brightness = before
            brightnessBefore = nil
        }
    }

    func stopSlideshow() {
        guard slideshowOn, let window = slideshowWindow else { return }
        dim(false)
        slideshowOn = false
        resting = false
        slideshowWindow = nil
        touched()
        UIView.animate(withDuration: 0.35) {
            window.alpha = 0
        } completion: { _ in
            window.isHidden = true
            window.rootViewController = nil
            window.windowScene?.windows.first { $0 !== window && $0.windowLevel == .normal }?.makeKey()
        }
    }
}

/// Hosts the slideshow without status bar or home indicator.
final class SlideshowController: UIHostingController<AnyView> {
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
