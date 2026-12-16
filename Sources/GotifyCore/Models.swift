import Foundation

public struct Message: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let appid: Int64
    public let message: String
    public let title: String?
    public let priority: Int?
    public let date: String?

    public init(id: Int64, appid: Int64, message: String, title: String? = nil, priority: Int? = nil, date: String? = nil) {
        self.id = id
        self.appid = appid
        self.message = message
        self.title = title
        self.priority = priority
        self.date = date
    }
}

// Application responses can contain application tokens. Decode only display metadata.
public struct Application: Codable, Identifiable, Equatable, Sendable {
    public let id: Int64
    public let name: String
    public let image: String
    enum CodingKeys: String, CodingKey { case id, name, image }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int64.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        image = try container.decodeIfPresent(String.self, forKey: .image) ?? ""
    }
}

public struct MessagePage: Decodable, Sendable {
    public struct Paging: Decodable, Sendable {
        public let size: Int
        public let since: Int64
        public let limit: Int
        public let next: String?
    }
    public let messages: [Message]
    public let paging: Paging
}
