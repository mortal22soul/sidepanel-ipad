import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import XCTest
@testable import SidepanelCore

final class TouchGestureTests: XCTestCase {
    private let frame = fittedVideoRect(
        video: CGSize(width: 1280, height: 960),
        in: CGRect(x: 0, y: 0, width: 1000, height: 600)
    )

    func testTapTargetsTheFittedVideoInsteadOfItsLetterbox() throws {
        XCTAssertEqual(frame, CGRect(x: 100, y: 0, width: 800, height: 600))
        var gesture = TouchGesture<Int>()
        let letterbox = CGPoint(x: 40, y: 300)
        XCTAssertTrue(gesture.begin(1, at: letterbox, in: frame).isEmpty)
        XCTAssertTrue(gesture.end(1, at: letterbox, in: frame).isEmpty)

        let center = CGPoint(x: 500, y: 300)
        XCTAssertTrue(gesture.begin(1, at: center, in: frame).isEmpty)
        let click = gesture.end(1, at: center, in: frame)
        XCTAssertEqual(click, [TouchPacket(.down, x: 32768, y: 32768), TouchPacket(.up, x: 32768, y: 32768)])
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(click[0]), as: UTF8.self), #"["down",32768,32768,0]"#)
    }

    func testDragClampsToTheScreenAndCancellationReleasesIt() {
        var gesture = TouchGesture<Int>()
        let origin = CGPoint(x: 500, y: 300)
        _ = gesture.begin(1, at: origin, in: frame)
        let drag = gesture.move(1, to: CGPoint(x: 1005, y: -20), in: frame)
        XCTAssertEqual(drag, [TouchPacket(.down, x: 32768, y: 32768), TouchPacket(.move, x: 65535, y: 0)])
        XCTAssertEqual(gesture.cancel(), [TouchPacket(.cancel)])
        XCTAssertTrue(gesture.cancel().isEmpty)
    }

    func testTwoFingerScrollDoesNotGenerateAClick() {
        var gesture = TouchGesture<Int>()
        _ = gesture.begin(1, at: CGPoint(x: 400, y: 400), in: frame)
        _ = gesture.begin(2, at: CGPoint(x: 600, y: 400), in: frame)
        let packets = gesture.move(1, to: CGPoint(x: 400, y: 280), in: frame)
        XCTAssertEqual(packets.map(\.kind), [.scroll])
        XCTAssertEqual(packets.first?.steps, 2)
        XCTAssertTrue(gesture.end(1, at: CGPoint(x: 400, y: 280), in: frame).isEmpty)
        XCTAssertTrue(gesture.end(2, at: CGPoint(x: 600, y: 400), in: frame).isEmpty)
    }
}
