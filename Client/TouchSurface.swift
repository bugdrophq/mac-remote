import AVFoundation
import SwiftUI

struct StreamSurface: UIViewRepresentable {
    let video: AVSampleBufferDisplayLayer
    let size: CGSize
    let grant: UUID?
    let resetClick: () -> Void
    let fitRequest: Int
    let send: (RemoteAction) -> Bool
    let sendScroll: (CGPoint, Int, Bool, UUID) -> Bool

    final class Surface: UIView, UIGestureRecognizerDelegate {
        private var video: AVSampleBufferDisplayLayer?
        private var content = CGSize.zero
        private var zoom: CGFloat = 1
        private var pan = CGSize.zero
        private var grant: UUID?
        private var send: ((RemoteAction) -> Bool)?
        private var sendScroll: ((CGPoint, Int, Bool, UUID) -> Bool)?
        private var resetClick: (() -> Void)?
        private var fitRequest = 0
        private var dragging = false
        private var lastBounds = CGSize.zero
        private var localPan: UIPanGestureRecognizer?
        private lazy var marginPan = UIPanGestureRecognizer(target: self, action: #selector(panView))
        private var viewport: Viewport { Viewport(bounds: bounds.size, content: content, zoom: zoom, pan: pan) }

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            let click = UITapGestureRecognizer(target: self, action: #selector(tap))
            let drag = UILongPressGestureRecognizer(target: self, action: #selector(hold))
            drag.minimumPressDuration = 0.4
            click.require(toFail: drag)
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll))
            scroll.maximumNumberOfTouches = 1
            scroll.require(toFail: drag)
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panView))
            pan.minimumNumberOfTouches = 2
            localPan = pan
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinchView))
            marginPan.maximumNumberOfTouches = 1
            for gesture in [click, drag, scroll, pan, pinch, marginPan] as [UIGestureRecognizer] {
                gesture.delegate = self
                addGestureRecognizer(gesture)
            }
        }

        required init?(coder: NSCoder) { nil }

        func update(_ value: StreamSurface) {
            if grant != value.grant || video !== value.video || content != value.size || fitRequest != value.fitRequest {
                fitRequest = value.fitRequest
                endDrag()
                zoom = 1
                pan = .zero
                gestureRecognizers?.forEach { $0.isEnabled = false; $0.isEnabled = true }
            }
            resetClick = value.resetClick
            grant = value.grant
            send = value.send
            sendScroll = value.sendScroll
            content = value.size
            if video !== value.video {
                video?.removeFromSuperlayer()
                video = value.video
                layer.addSublayer(value.video)
            }
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != lastBounds {
                resetClick?()
                endDrag()
                gestureRecognizers?.forEach { $0.isEnabled = false; $0.isEnabled = true }
                lastBounds = bounds.size
            }
            let mapping = viewport
            zoom = mapping.zoom
            pan = mapping.pan
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video?.frame = mapping.image
            CATransaction.commit()
        }

        // Route at touch-down. A swipe from the letterbox must never become
        // a remote scroll or drag when the finger crosses onto the image.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gesture === localPan || gesture is UIPinchGestureRecognizer { return true }
            if gesture is UILongPressGestureRecognizer && dragging {
                // A second contact cancels even if it lands outside the image.
                endDrag()
                return true
            }
            let onImage = viewport.normalized(touch.location(in: self)) != nil
            if !onImage { resetClick?() }
            return gesture === marginPan ? !onImage && zoom > 1 : onImage
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (gesture is UIPinchGestureRecognizer && other === localPan) ||
                (other is UIPinchGestureRecognizer && gesture === localPan)
        }

        @objc private func tap(_ gesture: UITapGestureRecognizer) {
            defer { resetClick?() }
            guard grant != nil, let point = viewport.normalized(gesture.location(in: self)) else { return }
            _ = send?(.click(point))
        }

        @objc private func scroll(_ gesture: UIPanGestureRecognizer) {
            guard let grant, let sendScroll else { return }
            let phase: Viewport.ScrollPhase
            switch gesture.state {
            case .changed where gesture.numberOfTouches == 1: phase = .moving
            case .ended where gesture.numberOfTouches <= 1: phase = .lifted
            case .cancelled, .failed: phase = .cancelled
            default: return
            }
            let rest = viewport.scrollRemainder(at: gesture.location(in: self),
                distance: gesture.translation(in: self).y, phase: phase) { point, delta, final in
                sendScroll(point, delta, final, grant)
            }
            gesture.setTranslation(CGPoint(x: 0, y: rest), in: self)
        }

        @objc private func hold(_ gesture: UILongPressGestureRecognizer) {
            // Only a normal finger lift commits a window move. A recognizer
            // cancellation, second finger or invalid location just releases.
            if gesture.state == .ended, dragging, gesture.numberOfTouches <= 1, grant != nil,
               let final = viewport.normalized(gesture.location(in: self)) {
                dragging = false
                _ = send?(.drop(final))
                return
            }
            guard grant != nil, gesture.numberOfTouches == 1,
                  let point = viewport.normalized(gesture.location(in: self)) else { endDrag(); return }
            switch gesture.state {
            case .began: dragging = send?(.begin(point)) == true
            case .changed where dragging: _ = send?(.move(point))
            default: endDrag()
            }
        }

        func endDrag() {
            if dragging { dragging = false; _ = send?(.end) }
        }

        @objc private func panView(_ gesture: UIPanGestureRecognizer) {
            resetClick?()
            endDrag()
            let delta = gesture.translation(in: self)
            pan = CGSize(width: pan.width + delta.x, height: pan.height + delta.y)
            gesture.setTranslation(.zero, in: self)
            pan = viewport.pan
            setNeedsLayout()
        }

        @objc private func pinchView(_ gesture: UIPinchGestureRecognizer) {
            resetClick?()
            endDrag()
            let prior = viewport
            let center = gesture.location(in: self)
            zoom = min(5, max(1, zoom * gesture.scale))
            gesture.scale = 1
            let factor = zoom / prior.zoom
            pan = CGSize(width: prior.pan.width * factor + (center.x - bounds.midX) * (1 - factor),
                         height: prior.pan.height * factor + (center.y - bounds.midY) * (1 - factor))
            pan = viewport.pan
            setNeedsLayout()
        }
    }

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ view: Surface, context: Context) { view.update(self) }
    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.endDrag() }
}
