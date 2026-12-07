import AppKit
import Foundation

/// Uses AppKit's native SVG image representation after rejecting active content
/// and external references. Vector data stays vector-backed until displayed.
enum SVGStaticRenderer {
    private static let maximumSourceBytes = 1_048_576
    private static let maximumDimension = 4096.0
    private static let maximumPixelArea = 16_777_216.0

    static func render(_ source: String) -> NSImage? {
        guard let data = source.data(using: .utf8),
              data.count <= maximumSourceBytes,
              !source.localizedCaseInsensitiveContains("<!DOCTYPE"),
              !source.localizedCaseInsensitiveContains("<!ENTITY"),
              let document = try? XMLDocument(xmlString: source, options: [.nodePreserveAll]),
              let root = document.rootElement(), root.name?.lowercased() == "svg",
              isSafe(root),
              let image = NSImage(data: data) else { return nil }

        let size = image.size
        guard size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0,
              size.width <= maximumDimension, size.height <= maximumDimension,
              size.width * size.height <= maximumPixelArea else { return nil }
        return image
    }

    private static func isSafe(_ element: XMLElement) -> Bool {
        let name = element.name?.lowercased() ?? ""
        guard !["script", "foreignobject", "iframe", "object", "embed"].contains(name) else {
            return false
        }

        for attribute in element.attributes ?? [] {
            let attributeName = attribute.name?.lowercased() ?? ""
            let value = attribute.stringValue ?? ""
            if attributeName == "href" || attributeName.hasSuffix(":href") {
                let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard normalized.hasPrefix("#") || normalized.hasPrefix("data:image/") else {
                    return false
                }
            }
            guard containsOnlyLocalOrEmbeddedUrls(value) else { return false }
        }

        for child in element.children ?? [] {
            if let childElement = child as? XMLElement, !isSafe(childElement) {
                return false
            }
            if child.kind == .text, !containsOnlyLocalOrEmbeddedUrls(child.stringValue ?? "") {
                return false
            }
        }
        return true
    }

    private static func containsOnlyLocalOrEmbeddedUrls(_ value: String) -> Bool {
        guard !value.localizedCaseInsensitiveContains("@import") else { return false }
        guard let expression = try? NSRegularExpression(
            pattern: #"url\(\s*['\"]?([^)'\"]+)['\"]?\s*\)"#,
            options: [.caseInsensitive]
        ) else { return false }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        for match in expression.matches(in: value, range: range) {
            guard match.numberOfRanges > 1,
                  let targetRange = Range(match.range(at: 1), in: value) else { return false }
            let target = value[targetRange].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard target.hasPrefix("#") || target.hasPrefix("data:image/") else { return false }
        }
        return true
    }
}
