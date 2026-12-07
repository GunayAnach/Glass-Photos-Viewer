import XCTest
@testable import GlassPhotoViewerCore

final class SVGSupportTests: XCTestCase {
    func testDecodeSvgRendersPathAsVectorImage() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("sample.svg")
        try """
        <svg xmlns="http://www.w3.org/2000/svg" width="32" height="24" viewBox="0 0 32 24">
          <rect width="32" height="24" fill="#ff0000"/>
          <path d="M8 6h16v12H8z" fill="#0000ff"/>
        </svg>
        """.write(to: url, atomically: true, encoding: .utf8)

        let image = try XCTUnwrap(ImagePipeline.decodeImageForTesting(at: url))
        XCTAssertEqual(image.size.width, 32)
        XCTAssertEqual(image.size.height, 24)
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let representation = NSBitmapImageRep(cgImage: cgImage)
        let center = try XCTUnwrap(representation.colorAt(x: cgImage.width / 2, y: cgImage.height / 2)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(center.blueComponent, 0.9)
    }

    func testRejectsActiveSVGContent() {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><script>alert(1)</script></svg>"#
        XCTAssertNil(SVGStaticRenderer.render(svg))
    }

    func testSvgIsIncludedInSupportedFiles() {
        XCTAssertTrue(ImagePipeline.isSupportedImageExtension("svg"))
    }
}
