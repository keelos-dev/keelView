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

    @ObservationIgnored private var lastTouch = Date()
    @ObservationIgnored private var active = true
    @ObservationIgnored private var slideshowWindow: UIWindow?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastRescan = Date()

    init() {
        library.configure(settings.connection, shuffle: settings.shuffle)
        #if DEBUG
        if ProcessInfo.processInfo.environment["KV_SCREEN"] == "settings" { settingsOpen = true }
        // KV_PAIRCODE: the text of a pairing code, as if it had been scanned.
        if let text = ProcessInfo.processInfo.environment["KV_PAIRCODE"] {
            Task {
                do {
                    paired(try await Pairing.connect(try Pairing.parse(text)))
                } catch {
                    NSLog("KV_PAIRCODE: %@", error.localizedDescription)
                }
            }
        }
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

    /// A code was scanned and its place answered.
    func paired(_ conn: Connection) {
        settings.connection = conn
        apply()
    }

    func touched() {
        lastTouch = Date()
    }

    func setActive(_ on: Bool) {
        active = on
        UIApplication.shared.isIdleTimerDisabled = on  // a photo frame stays lit
        if on { touched() }
    }

    private func tick() {
        guard active else { return }
        // New photos on the share show up without anyone asking.
        if Date().timeIntervalSince(lastRescan) > 3 * 3600 {
            lastRescan = Date()
            library.rescan()
        }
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
    }

    func stopSlideshow() {
        guard slideshowOn, let window = slideshowWindow else { return }
        slideshowOn = false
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
