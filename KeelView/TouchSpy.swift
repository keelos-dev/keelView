import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Sees every touch in its window and never recognizes anything, so nothing else is disturbed.
final class TouchSpy: UIGestureRecognizer {
    var onTouch: (() -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { onTouch?() }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { onTouch?() }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch?()
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }

    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
}

/// Puts a TouchSpy on the window this view lands in.
struct WindowTouchSpy: UIViewRepresentable {
    let onTouch: () -> Void

    func makeUIView(context: Context) -> SpyView {
        let view = SpyView()
        view.onTouch = onTouch
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SpyView, context: Context) {
        view.onTouch = onTouch
    }

    final class SpyView: UIView {
        var onTouch: (() -> Void)?
        private weak var spy: TouchSpy?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let spy { spy.view?.removeGestureRecognizer(spy) }
            guard let window else { return }
            let made = TouchSpy()
            made.onTouch = { [weak self] in self?.onTouch?() }
            window.addGestureRecognizer(made)
            spy = made
        }
    }
}
