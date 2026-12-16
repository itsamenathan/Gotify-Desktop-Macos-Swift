import Foundation

public struct MessageImage: Identifiable, Sendable {
    public let id: Int
    public let url: URL
    public let alt: String

    private static let pattern = try! NSRegularExpression(pattern: #"(?<!!)(?<!\\)!\[([^\]\r\n]*)\]\((https?://[^\s)]+)\)"#, options: .caseInsensitive)

    public static func extract(from text: String) -> (body: String, images: [MessageImage]) {
        guard text.contains("![") else { return (text, []) }
        let source = text as NSString
        let body = NSMutableString(string: text)
        var images: [MessageImage] = []
        var ranges: [NSRange] = []
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            guard let url = URL(string: source.substring(with: match.range(at: 2))),
                  PreviewSafety.validate(url) != nil else { continue }
            images.append(MessageImage(id: match.range.location, url: url, alt: source.substring(with: match.range(at: 1))))
            ranges.append(match.range)
            if images.count == 4 { break }
        }
        for range in ranges.reversed() { body.deleteCharacters(in: range) }
        return ((body as String).trimmingCharacters(in: .whitespacesAndNewlines), images)
    }
}
