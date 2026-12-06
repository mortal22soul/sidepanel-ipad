import SwiftUI
@preconcurrency import WebRTC

struct VideoSurface: UIViewRepresentable {
    let track: RTCVideoTrack
    let send: (TouchPacket) -> Void
    let onFirstFrame: () -> Void

    func makeUIView(context: Context) -> TouchVideoView {
        let view = TouchVideoView()
        view.update(track: track, send: send, onFirstFrame: onFirstFrame)
        return view
    }

    func updateUIView(_ view: TouchVideoView, context: Context) {
        view.update(track: track, send: send, onFirstFrame: onFirstFrame)
    }

    static func dismantleUIView(_ view: TouchVideoView, coordinator: ()) {
        view.detach()
    }
}

final class TouchVideoView: UIView, RTCVideoViewDelegate {
    private let renderer = RTCMTLVideoView(frame: .zero)
    private var track: RTCVideoTrack?
    private var send: ((TouchPacket) -> Void)?
    private var input = TouchGesture<ObjectIdentifier>()
    private var videoSize = CGSize.zero
    private var contentRect = CGRect.zero
    private var firstFrameObserver: FirstFrameObserver?

    init() {
        super.init(frame: .zero)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        renderer.videoContentMode = .scaleAspectFit
        renderer.isUserInteractionEnabled = false
        renderer.delegate = self
        addSubview(renderer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init() to create the video view.")
    }

    func update(track: RTCVideoTrack, send: @escaping (TouchPacket) -> Void, onFirstFrame: @escaping () -> Void) {
        self.send = send
        guard self.track !== track else { return }
        removeVideoRenderers()
        self.track = track
        let observer = FirstFrameObserver { [weak self, weak track] in
            guard let self, let track, self.track === track else { return }
            if let observer = self.firstFrameObserver {
                track.remove(observer)
                self.firstFrameObserver = nil
            }
            onFirstFrame()
        }
        firstFrameObserver = observer
        track.add(renderer)
        track.add(observer)
    }

    func detach() {
        emit(input.cancel())
        removeVideoRenderers()
        track = nil
        send = nil
    }

    private func removeVideoRenderers() {
        track?.remove(renderer)
        if let firstFrameObserver {
            track?.remove(firstFrameObserver)
            self.firstFrameObserver = nil
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        renderer.frame = bounds
        let rect = fittedVideoRect(video: videoSize, in: bounds)
        if contentRect != rect {
            emit(input.cancel())
            contentRect = rect
        }
    }

    nonisolated func videoView(_ videoView: RTCVideoRenderer, didChangeVideoSize size: CGSize) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.track != nil, size.width > 0, size.height > 0 else { return }
            self.videoSize = size
            self.setNeedsLayout()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            emit(input.begin(ObjectIdentifier(touch), at: touch.location(in: self), in: contentRect))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            emit(input.move(ObjectIdentifier(touch), to: touch.location(in: self), in: contentRect))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            emit(input.end(ObjectIdentifier(touch), at: touch.location(in: self), in: contentRect))
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        emit(input.cancel())
    }

    private func emit(_ packets: [TouchPacket]) {
        for packet in packets { send?(packet) }
    }
}

// The renderer's size callback can precede decoded video.
private final class FirstFrameObserver: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private let lock = NSLock()
    private var received = false
    private let onFrame: @MainActor () -> Void

    init(onFrame: @escaping @MainActor () -> Void) {
        self.onFrame = onFrame
    }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard frame != nil else { return }
        lock.lock()
        let first = !received
        received = true
        lock.unlock()
        if first {
            DispatchQueue.main.async { [onFrame] in onFrame() }
        }
    }
}
