import SwiftUI
import AppKit
import GotifyCore

@MainActor final class PreviewCache: ObservableObject {
    final class Item: NSObject {
        let preview: LinkPreview
        let image: NSImage?
        init(_ preview: LinkPreview) {
            self.preview = preview
            if let data = preview.imageData, let source = CGImageSourceCreateWithData(data as CFData, nil),
               let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: preview.title.isEmpty ? 560 : 144] as CFDictionary) {
                image = NSImage(cgImage: thumbnail, size: NSSize(width: thumbnail.width, height: thumbnail.height))
            } else { image = nil }
        }
    }
    @Published private(set) var revision = 0
    private let items = NSCache<NSString, Item>()
    private var inFlight: [String: Task<LinkPreview?, Never>] = [:]
    private var token: String?
    private var epoch = 0

    init() { items.countLimit = 48; items.totalCostLimit = 8 * 1024 * 1024 }
    private func key(_ url: URL, _ inline: Bool) -> String { (inline ? "image:" : "page:") + url.absoluteString }
    func item(_ url: URL, inline: Bool = false) -> Item? { items.object(forKey: key(url, inline) as NSString) }
    func clear() { token = nil; items.removeAllObjects(); epoch &+= 1; revision &+= 1 }
    func configure(_ credential: String) { token = credential }

    func load(_ url: URL, inline: Bool = false) async {
        guard let token, !token.isEmpty else { return }
        let startedEpoch = epoch
        let id = key(url, inline)
        let workID = "\(epoch):" + id
        for _ in 0..<60 where inFlight.count >= 2 && inFlight[workID] == nil {
            do { try await Task.sleep(nanoseconds: 500_000_000) } catch { return }
        }
        guard !Task.isCancelled, epoch == startedEpoch, item(url, inline: inline) == nil else { return }
        if let shared = inFlight[workID] { _ = await shared.value; return }
        guard inFlight.count < 2 else { return }
        let work = Task.detached(priority: .utility) {
            inline ? LinkPreviewLoader.loadImage(url, forbiddenToken: token) : LinkPreviewLoader.load(url, forbiddenToken: token)
        }
        inFlight[workID] = work
        defer { inFlight[workID] = nil }
        guard let result = await work.value, startedEpoch == epoch else { return }
        let item = Item(result)
        items.setObject(item, forKey: id as NSString, cost: (result.imageData?.count ?? 0) + (item.image == nil ? 0 : (inline ? 560 * 560 : 144 * 144) * 4) + 2048)
        revision &+= 1
    }
}

struct PreviewView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var cache: PreviewCache
    @AppStorage("linkPreviews") private var enabled = true
    let message: Message
    init(model: AppModel, message: Message) { self.model = model; self.message = message; self.cache = model.previews }

    private var url: URL? {
        guard enabled, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let range = NSRange(message.message.startIndex..., in: message.message)
        for match in detector.matches(in: message.message, range: range) {
            guard let url = match.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  let swiftRange = Range(match.range, in: message.message) else { continue }
            // Markdown link destinations are not plain URLs.
            if swiftRange.lowerBound > message.message.startIndex, message.message[message.message.index(before: swiftRange.lowerBound)] == "(" { continue }
            return url
        }
        return nil
    }

    var body: some View {
        if let url {
            Group {
                if let item = cache.item(url) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.preview.site).font(.caption).foregroundStyle(.secondary)
                            Text(item.preview.title).font(.caption.bold()).lineLimit(2)
                            if let description = item.preview.description { Text(description).font(.caption).lineLimit(3) }
                        }
                        Spacer(minLength: 0)
                        if let image = item.image { Image(nsImage: image).resizable().scaledToFill().frame(width: 58, height: 58).clipped() }
                    }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
            }.task(id: "\(url.absoluteString.hashValue):\(model.tokenAvailable)") {
                await cache.load(url)
            }
        }
    }
}

struct InlineMessageImage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var cache: PreviewCache
    let source: MessageImage
    let compact: Bool
    @AppStorage("linkPreviews") private var enabled = true
    @State private var finished = false

    var body: some View {
        if enabled {
            Group {
                if let image = cache.item(source.url, inline: true)?.image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(maxWidth: compact ? 280 : 440, maxHeight: compact ? 200 : 280, alignment: .leading)
                        .accessibilityLabel(source.alt.isEmpty ? "Message image" : source.alt)
                } else {
                    Label(source.alt.isEmpty ? (finished ? "Image unavailable" : "Message image") : source.alt, systemImage: "photo")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.task(id: "\(source.url.absoluteString):\(model.tokenAvailable)") {
                await cache.load(source.url, inline: true)
                finished = true
            }
        } else {
            Label(source.alt.isEmpty ? "Image previews off" : source.alt, systemImage: "photo").font(.caption)
        }
    }
}
