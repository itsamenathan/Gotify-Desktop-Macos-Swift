import Foundation

public enum GotifyError: LocalizedError, Equatable {
    case invalidURL
    case invalidResponse
    case unauthorized
    case httpStatus(Int)
    case invalidPagination
    case responseTooLarge

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Enter a valid HTTP or HTTPS server URL without credentials or a query."
        case .invalidResponse: return "The server returned an invalid response."
        case .unauthorized: return "The server rejected the client token."
        case .httpStatus(let code): return "The server returned HTTP \(code)."
        case .invalidPagination: return "The server returned invalid message pagination."
        case .responseTooLarge: return "The server response exceeded the size limit."
        }
    }
}

/// Constructs endpoints under the configured path prefix without putting credentials in the URL.
public struct GotifyEndpoint: Sendable {
    private let base: URL

    public init(_ value: String) throws {
        guard var components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              components.host != nil, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { throw GotifyError.invalidURL }
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !components.path.isEmpty { components.path = "/" + components.path }
        guard let url = components.url else { throw GotifyError.invalidURL }
        base = url
    }

    public func url(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw GotifyError.invalidURL }
        components.path += "/" + path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw GotifyError.invalidURL }
        return url
    }

    public func imagePath(_ image: String) throws -> String {
        guard let parts = URLComponents(string: image), parts.scheme == nil, parts.host == nil,
              parts.query == nil, parts.fragment == nil else { throw GotifyError.invalidURL }
        let segments = parts.path.split(separator: "/").map(String.init)
        guard !segments.isEmpty, !segments.contains("."), !segments.contains("..") else { throw GotifyError.invalidURL }
        let baseSegments = base.path.split(separator: "/").map(String.init)
        let relative = segments.starts(with: baseSegments) ? Array(segments.dropFirst(baseSegments.count)) : segments
        guard !relative.isEmpty else { throw GotifyError.invalidURL }
        return relative.joined(separator: "/")
    }

    public func request(_ path: String, token: String, method: String = "GET", query: [URLQueryItem] = []) throws -> URLRequest {
        var request = URLRequest(url: try url(path, query: query))
        request.httpMethod = method
        request.setValue(token, forHTTPHeaderField: "X-Gotify-Key")
        request.timeoutInterval = 20
        return request
    }
}

/// Rejects redirects: credentials must never be forwarded to another origin.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public final class GotifyAPI {
    private let endpoint: GotifyEndpoint
    private let token: String
    private let delegate = NoRedirects()
    private let session: URLSession
    deinit { session.invalidateAndCancel() }

    public init(baseURL: String, token: String) throws {
        endpoint = try GotifyEndpoint(baseURL)
        session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        self.token = token
    }

    private func data(_ path: String, method: String = "GET", query: [URLQueryItem] = []) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: endpoint.request(path, token: token, method: method, query: query))
        guard let response = response as? HTTPURLResponse else { throw GotifyError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 401 || response.statusCode == 403 { throw GotifyError.unauthorized }
            throw GotifyError.httpStatus(response.statusCode)
        }
        let maximum = 8 * 1024 * 1024
        guard response.expectedContentLength < 0 || response.expectedContentLength <= maximum else { throw GotifyError.responseTooLarge }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximum else { throw GotifyError.responseTooLarge }
            data.append(byte)
        }
        return data
    }

    public func webSocket() throws -> URLSessionWebSocketTask {
        var request = try endpoint.request("stream", token: token)
        guard let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw GotifyError.invalidURL }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        guard let streamURL = components.url else { throw GotifyError.invalidURL }
        request.url = streamURL
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 1_048_576
        return task
    }

    public func applications() async throws -> [Application] {
        try JSONDecoder().decode([Application].self, from: await data("application"))
    }

    public func imageData(path: String, maximumBytes: Int = 524_288) async throws -> Data {
        let safePath = try endpoint.imagePath(path)
        let (bytes, response) = try await session.bytes(for: endpoint.request(safePath, token: token))
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              response.mimeType?.lowercased().hasPrefix("image/") == true,
              response.expectedContentLength < 0 || response.expectedContentLength <= maximumBytes else { throw GotifyError.invalidResponse }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw GotifyError.invalidResponse }
            data.append(byte)
        }
        return data
    }

    public func deleteMessage(id: Int64) async throws {
        _ = try await data("message/\(id)", method: "DELETE")
    }

    public func recentMessages(limit: Int) async throws -> [Message] {
        let limit = min(max(limit, 1), 2000)
        var messages: [Message] = []
        var seen = Set<Int64>()
        var cursor: Int64?
        while messages.count < limit {
            let size = min(200, limit - messages.count)
            var query = [URLQueryItem(name: "limit", value: String(size))]
            if let cursor { query.append(URLQueryItem(name: "since", value: String(cursor))) }
            let page = try JSONDecoder().decode(MessagePage.self, from: await data("message", query: query))
            for message in page.messages where seen.insert(message.id).inserted { messages.append(message) }
            guard !page.messages.isEmpty, let next = page.paging.next, !next.isEmpty else { break }
            let nextCursor = page.paging.since
            guard nextCursor > 0, cursor == nil || nextCursor < cursor! else { throw GotifyError.invalidPagination }
            cursor = nextCursor
        }
        return Array(messages.prefix(limit))
    }
}
