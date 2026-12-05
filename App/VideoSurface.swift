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
    private var onFirstFrame: (() -> Void)?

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
        self.track?.remove(renderer)
        self.track = track
        self.onFirstFrame = onFirstFrame
        track.add(renderer)
    }

    func detach() {
        emit(input.cancel())
        track?.remove(renderer)
        track = nil
        send = nil
        onFirstFrame = nil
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
            let notify = self.onFirstFrame
            self.onFirstFrame = nil
            notify?()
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
