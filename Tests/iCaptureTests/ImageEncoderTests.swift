import AppKit
import XCTest

final class ImageEncoderTests: XCTestCase {
    func testDownscalesUntilUnderByteLimit() throws {
        let noisy = TestImages.noise(width: 4000, height: 3000)
        let data = try ImageEncoder.png(from: noisy, maxBytes: 1_000_000)
        XCTAssertLessThanOrEqual(data.count, 1_000_000)
        XCTAssertLessThan(try XCTUnwrap(NSBitmapImageRep(data: data)).pixelsWide, 4000)
    }

    func testKeepsSmallImageAtFullResolution() throws {
        let img = TestImages.solid(width: 600, height: 200)
        let data = try ImageEncoder.png(from: img)
        XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 600)
    }

    func testClampsLongSideToMaxDimension() throws {
        let img = TestImages.solid(width: 1000, height: 100)
        let data = try ImageEncoder.png(from: img, maxDimension: 500)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(rep.pixelsWide, 500)
        XCTAssertEqual(rep.pixelsHigh, 50)
    }

    func testEnlargesNonRetinaCaptureToTwoPixelsPerPoint() throws {
        let img = TestImages.solid(width: 300, height: 100)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try ImageEncoder.png(from: img, pixelsPerPoint: 1)))
        XCTAssertEqual(rep.pixelsWide, 600)
        XCTAssertEqual(rep.pixelsHigh, 200)
    }

    func testKeepsRetinaAndHigherCapturesAtCapturedSize() throws {
        let img = TestImages.solid(width: 300, height: 100)
        for scale: CGFloat in [2, 3] {
            let data = try ImageEncoder.png(from: img, pixelsPerPoint: scale)
            XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 300, "pixelsPerPoint \(scale)")
        }
    }

    func testUpscaleFactor() {
        XCTAssertEqual(ImageEncoder.upscaleFactor(pixelsPerPoint: 1), 2)
        XCTAssertEqual(ImageEncoder.upscaleFactor(pixelsPerPoint: 1.5), 2.0 / 1.5, accuracy: 0.0001)
        XCTAssertEqual(ImageEncoder.upscaleFactor(pixelsPerPoint: 2), 1)
        XCTAssertEqual(ImageEncoder.upscaleFactor(pixelsPerPoint: 3), 1)
        XCTAssertEqual(ImageEncoder.upscaleFactor(pixelsPerPoint: 0), 1)
    }

    func testEnlargementStillRespectsMaxDimension() throws {
        let img = TestImages.solid(width: 1000, height: 100)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try ImageEncoder.png(from: img, pixelsPerPoint: 1, maxDimension: 1500)))
        XCTAssertEqual(rep.pixelsWide, 1500)
        XCTAssertEqual(rep.pixelsHigh, 150)
    }

    /// Each retry resamples the original, so after n retries the width is exactly original × 0.8ⁿ (not compounded rounding).
    func testShrinkRetriesResampleTheOriginal() throws {
        let noisy = TestImages.noise(width: 2000, height: 1000)
        let data = try ImageEncoder.png(from: noisy, maxBytes: 600_000)
        let width = try XCTUnwrap(NSBitmapImageRep(data: data)).pixelsWide
        let expected = (1...20).map { Int((2000 * pow(0.8, Double($0))).rounded()) }
        XCTAssertTrue(expected.contains(width), "width \(width) is not 2000 × 0.8ⁿ")
    }

    func testThrowsWhenImageCannotShrinkFurther() {
        let img = TestImages.noise(width: 2, height: 2)
        XCTAssertThrowsError(try ImageEncoder.png(from: img, maxBytes: 10)) { error in
            XCTAssertEqual(error as? ImageEncoderError, .cannotFitInLimit)
        }
    }
}
