import Foundation

public struct LinkPreview: Sendable {
    public let site: String
    public let title: String
    public let description: String?
    public let imageData: Data?
}

/// A deliberately narrow preview client. Each redirect is resolved and checked independently,
/// and curl is pinned to the approved IPv4 address so a later DNS answer cannot change the peer.
public enum LinkPreviewLoader {
    struct Response {
        let status: Int
        let headers: [String: String]
        let body: Data
        let url: URL
    }

    public static func loadImage(_ url: URL, forbiddenToken: String?) -> LinkPreview? {
        guard let result = fetch(url, forbiddenToken: forbiddenToken, request: { url, host, port, ip in
            request(url, host, port, ip, limit: 2 * 1024 * 1024)
        }), result.headers["content-type"]?.lowercased().hasPrefix("image/") == true else { return nil }
        return LinkPreview(site: result.url.host ?? "", title: "", description: nil, imageData: result.body)
    }

    public static func load(_ url: URL, forbiddenToken: String? = nil) -> LinkPreview? {
        guard let response = fetch(url, forbiddenToken: forbiddenToken),
              response.headers["content-type"]?.lowercased().contains("text/html") == true,
              let html = String(data: response.body, encoding: .utf8) else { return nil }
        let tags = matches(#"(?is)<meta\b[^>]*>"#, in: html)
        var fields: [String: String] = [:]
        for tag in tags {
            var attributes: [String: String] = [:]
            let pattern = #"(?is)([a-zA-Z_:][a-zA-Z0-9_:.-]*)\s*=\s*(?:\"([^\"]*)\"|'([^']*)'|([^\s>]+))"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(tag.startIndex..., in: tag)
            for match in regex.matches(in: tag, range: range) {
                guard let keyRange = Range(match.range(at: 1), in: tag) else { continue }
                let value = (2...4).compactMap { Range(match.range(at: $0), in: tag).map { String(tag[$0]) } }.first ?? ""
                attributes[String(tag[keyRange]).lowercased()] = value
            }
            if let name = attributes["property"] ?? attributes["name"], let value = attributes["content"] {
                fields[name.lowercased()] = decodeEntities(value)
            }
        }
        let titleTag = matches(#"(?is)<title\b[^>]*>(.*?)</title\s*>"#, in: html).first
        let title = (fields["og:title"] ?? titleTag.map { $0.replacingOccurrences(of: #"(?is)</?title\b[^>]*>"#, with: "", options: .regularExpression) } ?? response.url.host ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let site = fields["og:site_name"] ?? response.url.host ?? "Website"
        let description = fields["og:description"] ?? fields["description"]
        var image: Data?
        if let imageURL = fields["og:image"].flatMap({ URL(string: $0, relativeTo: response.url)?.absoluteURL }),
           let result = fetch(imageURL, forbiddenToken: forbiddenToken),
           result.headers["content-type"]?.lowercased().hasPrefix("image/") == true {
            image = result.body
        }
        return LinkPreview(site: String(site.prefix(120)), title: String(decodeEntities(title).prefix(300)), description: description.map { String($0.prefix(500)) }, imageData: image)
    }

    static func fetch(_ original: URL, forbiddenToken: String?,
                      resolve: (String) -> String? = PreviewSafety.resolvePublicIPv4,
                      request: (URL, String, Int, String) -> Response? = { LinkPreviewLoader.request($0, $1, $2, $3, limit: 262_144) }) -> Response? {
        var url = original
        for _ in 0...3 {
            let decoded = url.absoluteString.removingPercentEncoding ?? url.absoluteString
            if let forbiddenToken, !forbiddenToken.isEmpty, decoded.contains(forbiddenToken) { return nil }
            guard let target = PreviewSafety.validate(url), let ip = resolve(target.host), PreviewSafety.isPublicIPv4(ip),
                  let response = request(url, target.host, target.port, ip) else { return nil }
            if [301, 302, 303, 307, 308].contains(response.status) {
                guard let location = response.headers["location"], let next = URL(string: location, relativeTo: url)?.absoluteURL else { return nil }
                url = next
                continue
            }
            return response.status == 200 ? response : nil
        }
        return nil
    }

    private static func request(_ url: URL, _ host: String, _ port: Int, _ ip: String, limit: Int) -> Response? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = ["--disable", "--silent", "--http1.1", "--include", "--max-time", "6", "--max-filesize", String(limit), "--noproxy", "*", "--proto", "=http,https", "--resolve", "\(host):\(port):\(ip)", "--", url.absoluteString]
        process.environment = [:]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        var data = Data()
        while true {
            let chunk = output.fileHandleForReading.readData(ofLength: 8192)
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count > limit + 65_536 { process.terminate(); process.waitUntilExit(); return nil }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let separator = Data("\r\n\r\n".utf8)
        var remaining = data
        while let boundary = remaining.range(of: separator) {
            let headerData = remaining[..<boundary.lowerBound]
            guard headerData.count <= 65_536, let headerText = String(data: headerData, encoding: .isoLatin1) else { return nil }
            let lines = headerText.components(separatedBy: "\r\n")
            guard let first = lines.first, let statusText = first.split(separator: " ").dropFirst().first, let status = Int(statusText) else { return nil }
            let body = Data(remaining[boundary.upperBound...])
            if (100...199).contains(status) { remaining = body; continue }
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let name = line[..<colon].lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[name] = value
            }
            guard body.count <= limit else { return nil }
            return Response(status: status, headers: headers, body: body, url: url)
        }
        return nil
    }

    private static func matches(_ pattern: String, in value: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: value, range: NSRange(value.startIndex..., in: value)).prefix(500).compactMap { Range($0.range, in: value).map { String(value[$0]) } }
    }

    private static func decodeEntities(_ value: String) -> String {
        value.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
