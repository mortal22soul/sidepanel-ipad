import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct TouchPacket: Equatable, Encodable {
    enum Kind: String, Encodable { case down, move, up, scroll, cancel }

    let kind: Kind
    let x: Int
    let y: Int
    let steps: Int

    init(_ kind: Kind, x: Int = 0, y: Int = 0, steps: Int = 0) {
        self.kind = kind
        self.x = x
        self.y = y
        self.steps = steps
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(kind)
        try values.encode(x)
        try values.encode(y)
        try values.encode(steps)
    }
}

struct TouchGesture<Contact: Hashable> {
    private enum Phase { case tap, drag, scroll }

    private var touches: [Contact: CGPoint] = [:]
    private var phase = Phase.tap
    private var scrollDistance: CGFloat = 0

    mutating func begin(_ id: Contact, at point: CGPoint, in frame: CGRect) -> [TouchPacket] {
        guard touches.count < 2, frame.contains(point) else { return [] }
        defer { touches[id] = point }
        if touches.count == 1 {
            let wasDragging = phase == .drag
            phase = .scroll
            scrollDistance = 0
            return wasDragging ? [TouchPacket(.cancel)] : []
        }
        return []
    }

    mutating func move(_ id: Contact, to point: CGPoint, in frame: CGRect) -> [TouchPacket] {
        guard let previous = touches[id], !frame.isEmpty else { return [] }
        switch phase {
        case .tap:
            guard hypot(point.x - previous.x, point.y - previous.y) >= 8 else { return [] }
            phase = .drag
            touches[id] = point
            return [packet(.down, at: previous, in: frame), packet(.move, at: point, in: frame)]
        case .drag:
            touches[id] = point
            return [packet(.move, at: point, in: frame)]
        case .scroll:
            touches[id] = point
            guard touches.count == 2 else { return [] }
            scrollDistance += (previous.y - point.y) / 2
            let steps = max(-8, min(8, Int(scrollDistance / 24)))
            guard steps != 0, let other = touches.first(where: { $0.key != id })?.value else { return [] }
            scrollDistance -= CGFloat(steps) * 24
            let center = CGPoint(x: (point.x + other.x) / 2, y: (point.y + other.y) / 2)
            return [packet(.scroll, at: center, in: frame, steps: steps)]
        }
    }

    mutating func end(_ id: Contact, at point: CGPoint, in frame: CGRect) -> [TouchPacket] {
        guard touches.removeValue(forKey: id) != nil else { return [] }
        defer {
            if touches.isEmpty {
                phase = .tap
                scrollDistance = 0
            }
        }
        guard !frame.isEmpty else { return phase == .drag ? [TouchPacket(.cancel)] : [] }
        switch phase {
        case .tap: return [packet(.down, at: point, in: frame), packet(.up, at: point, in: frame)]
        case .drag: return [packet(.up, at: point, in: frame)]
        case .scroll: return []
        }
    }

    mutating func cancel() -> [TouchPacket] {
        let wasDragging = phase == .drag
        touches.removeAll()
        phase = .tap
        scrollDistance = 0
        return wasDragging ? [TouchPacket(.cancel)] : []
    }

    private func packet(_ kind: TouchPacket.Kind, at point: CGPoint, in frame: CGRect, steps: Int = 0) -> TouchPacket {
        func coordinate(_ fraction: CGFloat) -> Int {
            Int(min(65535, max(0, fraction * 65536)))
        }
        return TouchPacket(
            kind, x: coordinate((point.x - frame.minX) / frame.width),
            y: coordinate((point.y - frame.minY) / frame.height), steps: steps
        )
    }
}

func fittedVideoRect(video: CGSize, in bounds: CGRect) -> CGRect {
    guard video.width > 0, video.height > 0, !bounds.isEmpty else { return .zero }
    let scale = min(bounds.width / video.width, bounds.height / video.height)
    let width = video.width * scale
    let height = video.height * scale
    return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
}
