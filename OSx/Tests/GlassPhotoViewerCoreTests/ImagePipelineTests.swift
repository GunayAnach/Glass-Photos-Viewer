import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import GlassPhotoViewerCore

final class ImagePipelineTests: XCTestCase {
    func testRequestDecodesOffMainThreadAndCachesResult() throws {
        let decoded = try XCTUnwrap(makeImage())
        let decodeStarted = expectation(description: "decode started")
        let completed = expectation(description: "completion")
        let url = URL(fileURLWithPath: "/tmp/photo.jpg")
        var decodedOnMainThread = true

        let pipeline = ImagePipeline(cacheByteLimit: 16 * 1_024 * 1_024) { requestedURL in
            XCTAssertEqual(requestedURL, url)
            decodedOnMainThread = Thread.isMainThread
            decodeStarted.fulfill()
            return decoded
        }

        pipeline.request(url) { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNotNil(image)
            completed.fulfill()
        }

        wait(for: [decodeStarted, completed], timeout: 2)
        XCTAssertFalse(decodedOnMainThread)
        XCTAssertNotNil(pipeline.cachedImage(for: url))
    }

    func testConcurrentRequestsForSameURLDecodeOnlyOnce() throws {
        let decoded = try XCTUnwrap(makeImage())
        let bothCompleted = expectation(description: "both completions")
        bothCompleted.expectedFulfillmentCount = 2
        let decodeLock = NSLock()
        var decodeCount = 0
        let url = URL(fileURLWithPath: "/tmp/photo.jpg")

        let pipeline = ImagePipeline { _ in
            decodeLock.lock()
            decodeCount += 1
            decodeLock.unlock()
            Thread.sleep(forTimeInterval: 0.05)
            return decoded
        }

        pipeline.request(url) { _ in bothCompleted.fulfill() }
        pipeline.request(url) { _ in bothCompleted.fulfill() }

        wait(for: [bothCompleted], timeout: 2)
        decodeLock.lock()
        let finalCount = decodeCount
        decodeLock.unlock()
        XCTAssertEqual(finalCount, 1)
    }

    func testCachedRequestCompletesWithoutAnotherDecode() throws {
        let decoded = try XCTUnwrap(makeImage())
        let first = expectation(description: "first request")
        let second = expectation(description: "cached request")
        let countLock = NSLock()
        var decodeCount = 0
        let url = URL(fileURLWithPath: "/tmp/photo.jpg")

        let pipeline = ImagePipeline { _ in
            countLock.lock()
            decodeCount += 1
            countLock.unlock()
            return decoded
        }

        pipeline.request(url) { _ in first.fulfill() }
        wait(for: [first], timeout: 2)
        pipeline.request(url) { _ in second.fulfill() }
        wait(for: [second], timeout: 2)

        countLock.lock()
        let finalCount = decodeCount
        countLock.unlock()
        XCTAssertEqual(finalCount, 1)
    }

    func testRemovingCachedImageForcesFreshDecode() throws {
        let decoded = try XCTUnwrap(makeImage())
        let first = expectation(description: "first request")
        let second = expectation(description: "fresh request")
        let lock = NSLock()
        var decodeCount = 0
        let url = URL(fileURLWithPath: "/tmp/photo.jpg")
        let pipeline = ImagePipeline { _ in
            lock.lock()
            decodeCount += 1
            lock.unlock()
            return decoded
        }

        pipeline.request(url) { _ in first.fulfill() }
        wait(for: [first], timeout: 2)
        pipeline.removeCachedImage(for: url)
        pipeline.request(url) { _ in second.fulfill() }
        wait(for: [second], timeout: 2)

        lock.lock()
        let finalCount = decodeCount
        lock.unlock()
        XCTAssertEqual(finalCount, 2)
    }

    func testDecodeAppliesExifOrientationBeforeFirstRotation() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("portrait-tagged.jpg")
        try writeJPEG(width: 4, height: 2, orientation: 6, to: url)
        let completed = expectation(description: "oriented decode")

        ImagePipeline().request(url) { image in
            XCTAssertEqual(image?.representations.first?.pixelsWide, 2)
            XCTAssertEqual(image?.representations.first?.pixelsHigh, 4)
            completed.fulfill()
        }

        wait(for: [completed], timeout: 2)
    }

    func testDecodeRendersSVGVectorPathAtDeclaredDimensions() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("fixture.svg")
        try Data("""
        <svg xmlns="http://www.w3.org/2000/svg" width="12" height="8" viewBox="0 0 12 8">
          <rect width="12" height="8" fill="#ff0000"/>
          <path d="M4 2h4v4H4z" fill="#0000ff"/>
        </svg>
        """.utf8).write(to: url)
        let completed = expectation(description: "SVG decode")

        ImagePipeline().request(url) { image in
            XCTAssertEqual(image?.size.width, 12)
            XCTAssertEqual(image?.size.height, 8)
            let cgImage = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            let representation = cgImage.map(NSBitmapImageRep.init(cgImage:))
            let centerColor = representation?.colorAt(
                x: (cgImage?.width ?? 0) / 2,
                y: (cgImage?.height ?? 0) / 2
            )?.usingColorSpace(.deviceRGB)
            XCTAssertGreaterThan(centerColor?.blueComponent ?? 0, 0.9)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    private func makeImage() -> NSImage? {
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()
        return image
    }

    private func writeJPEG(width: Int, height: Int, orientation: Int, to url: URL) throws {
        let colorSpace = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImagePropertyOrientation: orientation] as CFDictionary
        )
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
