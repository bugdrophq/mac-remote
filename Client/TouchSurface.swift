import AVFoundation
import SwiftUI

struct StreamSurface: UIViewRepresentable {
    let video: AVSampleBufferDisplayLayer
    let size: CGSize
    let grant: UUID?
    let mode: InputMode
    let resetClick: () -> Void
    let fitRequest: Int
    let touchRevision: UInt64
    let trackpad: Bool
    let blocked: Bool
    let registerIdle: (@escaping (UUID) -> Bool) -> Void
    let registerFlush: (@escaping () -> Void) -> Void
    let gestureStart: () -> UInt64
    let record: (GestureSummary, UInt64, UUID?) -> Void
    let send: (RemoteAction) -> Bool
    let sendScroll: (CGPoint, Int, Bool, UUID) -> Bool

    final class Surface: UIView, UIGestureRecognizerDelegate {
        private var video: AVSampleBufferDisplayLayer?
        private var content = CGSize.zero
        private var zoom: CGFloat = 1
        private var pan = CGSize.zero
        private var grant: UUID?
        private var mode = InputMode.tap
        private var send: ((RemoteAction) -> Bool)?
        private var sendScroll: ((CGPoint, Int, Bool, UUID) -> Bool)?
        private var resetClick: (() -> Void)?
        private var fitRequest = 0
        private var touchRevision: UInt64 = 0
        private var dragging = false
        private var blocked = false
        private var trackpad = false
        #if DEBUG
        private var revision = 0
        private var gestureStart: (() -> UInt64)?
        private var record: ((GestureSummary, UInt64, UUID?) -> Void)?
        private var summary: GestureSummary?
        private var before: UInt64 = 0
        private var contactID = 0

        // Observe only touches starting on the image surface. Never observe
        // standalone controls, keyboard touches or the contents of a view.
        private func observe(_ touches: [UITouch], total: Int) {
            guard !blocked else { return }
            if summary == nil, let touch = touches.first(where: { $0.view === self }) {
                before = gestureStart?() ?? 0
                contactID += 1
                let margin = viewport.normalized(touch.location(in: self)) == nil
                summary = GestureSummary(result: grant == nil ? .viewOnly : margin && !trackpad ? .margin : .ended,
                                         landscape: bounds.width > bounds.height, zoomed: zoom > 1,
                                         trackpad: trackpad, margin: margin, revision: revision)
            }
            if total > (summary?.fingers ?? 0) { summary?.fingers = total }
            if total > 1, touches.contains(where: { $0.view !== self }) { summary?.overlay = true }
        }

        private func finishContact(cancelled: Bool) {
            // The window recognizer can run before the surface recognizers.
            let id = contactID
            DispatchQueue.main.async { [weak self] in
                guard let self, self.contactID == id else { return }
                self.flush(cancelled: cancelled)
            }
        }

        private func flush(cancelled: Bool) {
            guard var value = summary else { return }
            summary = nil
            if cancelled { value.result = .cancelled }
            else if value.kind == .contact && value.fingers > 1 { value.result = .multiple }
            record?(value, before, grant)
        }
        #endif
        private var pointer: CGPoint?
        private let marker = CAShapeLayer()
        // A second finger may land on a SwiftUI control outside this view.
        // Count contacts only, without recognizing or delaying any gesture.
        private final class Contacts: UIGestureRecognizer {
            weak var surface: Surface?
            var cancelInput: (() -> Void)?
            var route = SurfaceContacts()

            override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
            override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
            override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
                guard let surface, !surface.blocked else { route.cancel(); return }
                let active = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled } ?? []
                route.begin(added: touches.count, total: active.count,
                            onSurface: touches.contains { $0.view === surface })
                #if DEBUG
                surface.observe(active, total: active.count)
                #endif
                if active.count > 1 { cancelInput?() }
            }
            override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
                route.end()
                if numberOfTouches <= touches.count {
                    #if DEBUG
                    surface?.finishContact(cancelled: false)
                    #endif
                    state = .failed
                }
            }
            override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
                #if DEBUG
                surface?.finishContact(cancelled: true)
                #endif
                route.cancel()
                cancelInput?()
                state = .failed
            }
        }
        private let contacts = Contacts(target: nil, action: nil)
        private var lastBounds = CGSize.zero
        private lazy var localPan = UIPanGestureRecognizer(target: self, action: #selector(panView))
        private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinchView))
        private lazy var marginPan = UIPanGestureRecognizer(target: self, action: #selector(panView))
        private var viewport: Viewport { Viewport(bounds: bounds.size, content: content, zoom: zoom, pan: pan) }

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            isMultipleTouchEnabled = true
            contacts.surface = self
            contacts.cancelsTouchesInView = false
            contacts.delaysTouchesEnded = false
            contacts.cancelInput = { [weak self] in
                self?.endDrag()
                self?.resetClick?()
            }
            marker.zPosition = 1
            marker.strokeColor = UIColor.white.cgColor
            marker.lineWidth = 2
            marker.fillColor = UIColor.systemBlue.withAlphaComponent(0.2).cgColor
            marker.shadowColor = UIColor.black.cgColor
            marker.shadowOpacity = 1
            marker.shadowRadius = 2
            marker.shadowOffset = .zero
            marker.opacity = 0
            layer.addSublayer(marker)
            let click = UITapGestureRecognizer(target: self, action: #selector(tap))
            let drag = UILongPressGestureRecognizer(target: self, action: #selector(hold))
            drag.minimumPressDuration = 0.4
            click.require(toFail: drag)
            let scroll = UIPanGestureRecognizer(target: self, action: #selector(scroll))
            scroll.maximumNumberOfTouches = 1
            scroll.require(toFail: drag)
            localPan.minimumNumberOfTouches = 2
            localPan.maximumNumberOfTouches = 2
            localPan.delegate = self
            pinch.delegate = self
            marginPan.maximumNumberOfTouches = 1
            for gesture in [click, drag, scroll, marginPan] as [UIGestureRecognizer] {
                gesture.delegate = self
                addGestureRecognizer(gesture)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Only local viewport motion may span the surface and its badges.
            // Remote recognizers stay on the surface.
            detachGestures()
            window?.addGestureRecognizer(contacts)
            window?.addGestureRecognizer(localPan)
            window?.addGestureRecognizer(pinch)
        }

        func detachGestures() {
            cancelGestures()
            for gesture in [contacts, localPan, pinch] as [UIGestureRecognizer] {
                gesture.view?.removeGestureRecognizer(gesture)
            }
        }

        func update(_ value: StreamSurface) {
            value.registerIdle { [weak self] expected in
                guard let self, window != nil, grant == expected, !blocked, !dragging else { return false }
                return contacts.numberOfTouches == 0
            }
            let reset = mode != value.mode || grant != value.grant || video !== value.video ||
                content != value.size || fitRequest != value.fitRequest
            if reset || trackpad != value.trackpad || blocked != value.blocked || touchRevision != value.touchRevision {
                touchRevision = value.touchRevision
                blocked = value.blocked
                cancelGestures()
                if reset || trackpad != value.trackpad { pointer = nil }
                trackpad = value.trackpad
            }
            if reset {
                fitRequest = value.fitRequest
                zoom = 1
                pan = .zero
            }
            #if DEBUG
            if reset { revision += 1 }
            value.registerFlush { [weak self] in self?.flush(cancelled: true) }
            gestureStart = value.gestureStart
            record = value.record
            #endif
            resetClick = value.resetClick
            mode = value.mode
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

        private func cancelGestures() {
            endDrag()
            #if DEBUG
            flush(cancelled: true)
            #endif
            contacts.route.cancel()
            for gesture in (gestureRecognizers ?? []) + [localPan, pinch] {
                gesture.isEnabled = false
                gesture.isEnabled = !blocked
            }
            marker.removeAllAnimations()
            marker.opacity = 0
        }

        // This is a local aim point, never a claim that the Mac accepted input.
        private func mark(_ point: CGPoint, pulse: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            marker.position = point
            let path = UIBezierPath(ovalIn: CGRect(x: -11, y: -11, width: 22, height: 22))
            path.append(UIBezierPath(ovalIn: CGRect(x: -1, y: -1, width: 2, height: 2)))
            marker.path = path.cgPath
            marker.opacity = trackpad ? 1 : 0
            if pulse {
                let effect = CABasicAnimation(keyPath: trackpad ? "transform.scale" : "opacity")
                effect.fromValue = trackpad ? 1.8 : 1
                effect.toValue = trackpad ? 1 : 0
                effect.duration = 0.45
                marker.add(effect, forKey: "tap")
            }
            CATransaction.commit()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != lastBounds {
                resetClick?()
                cancelGestures()
                pointer = nil
                #if DEBUG
                revision += 1
                #endif
                lastBounds = bounds.size
            }
            let mapping = viewport
            zoom = mapping.zoom
            pan = mapping.pan
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video?.frame = mapping.image
            if trackpad, !blocked, grant != nil, let position = mapping.pointer(pointer) {
                pointer = position
                mark(position, pulse: false)
            }
            CATransaction.commit()
        }

        // Route at touch-down. A swipe from the letterbox must never become
        // a remote scroll or drag when the finger crosses onto the image.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard !blocked else { return false }
            if gesture === localPan || gesture === pinch {
                return window != nil && touch.window === window && !isHidden &&
                    bounds.contains(touch.location(in: self))
            }
            if trackpad { return gesture !== marginPan && !(gesture is UILongPressGestureRecognizer) }
            let onImage = viewport.normalized(touch.location(in: self)) != nil
            if !onImage { resetClick?() }
            return gesture === marginPan ? !onImage && zoom > 1 : onImage
        }

        override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            if gesture === localPan || gesture === pinch {
                return !blocked && contacts.route.pair && gesture.numberOfTouches == 2
            }
            return !blocked && contacts.route.single
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (gesture === pinch && other === localPan) || (other === pinch && gesture === localPan)
        }

        @objc private func tap(_ gesture: UITapGestureRecognizer) {
            #if DEBUG
            summary?.kind = .tap
            if !contacts.route.single { summary?.result = .multiple }
            #endif
            defer { resetClick?() }
            guard !blocked, contacts.route.single, grant != nil,
                  let location = trackpad ? pointer : gesture.location(in: self),
                  let point = viewport.normalized(location) else { return }
            mark(location, pulse: true)
            let sent = send?(.click(point))
            #if DEBUG
            if sent != true { summary?.result = .unavailable }
            flush(cancelled: false)
            #endif
        }

        @objc private func scroll(_ gesture: UIPanGestureRecognizer) {
            guard !blocked, contacts.route.single else { return }
            // The grant and mode are fixed for the whole gesture. A change
            // cancels the recognizer before updating either value. At Fit
            // the viewport clamps both axes to zero and consumes the swipe.
            if !trackpad && !mode.scrolls {
                panView(gesture)
                return
            }
            #if DEBUG
            if gesture.state == .began { summary?.kind = trackpad ? .aim : .scroll }
            #endif
            guard let grant, let sendScroll else { return }
            if trackpad {
                guard gesture.state == .began || gesture.state == .changed || gesture.state == .ended else { return }
                pointer = viewport.pointer(pointer, movingBy: gesture.translation(in: self))
                gesture.setTranslation(.zero, in: self)
                setNeedsLayout()
                return
            }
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
            #if DEBUG
            if gesture.state == .began { summary?.kind = .drag }
            #endif
            guard !blocked, contacts.route.single, !trackpad, mode.edits else { endDrag(); return }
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
            guard gesture === localPan ? contacts.route.pair : contacts.route.single else { return }
            #if DEBUG
            if gesture.state == .began { summary?.kind = .pan }
            #endif
            guard !blocked, gesture.state == .began || gesture.state == .changed else { return }
            resetClick?()
            endDrag()
            let delta = gesture.translation(in: self)
            pan = CGSize(width: pan.width + delta.x, height: pan.height + delta.y)
            gesture.setTranslation(.zero, in: self)
            let adjusted = viewport.pan
            #if DEBUG
            if adjusted.width != pan.width { summary?.clampedX = true }
            if adjusted.height != pan.height { summary?.clampedY = true }
            #endif
            pan = adjusted
            setNeedsLayout()
        }

        @objc private func pinchView(_ gesture: UIPinchGestureRecognizer) {
            guard contacts.route.pair else { return }
            #if DEBUG
            if gesture.state == .began { summary?.kind = .pinch }
            #endif
            guard !blocked, gesture.state == .began || gesture.state == .changed else { return }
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
    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.detachGestures() }
}
