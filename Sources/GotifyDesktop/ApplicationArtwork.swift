import AppKit
import GotifyCore

@MainActor final class ApplicationArtwork: ObservableObject {
    private let disk: IconCache
    private let images = NSCache<NSString, NSImage>()
    private var paths: [Int64: String] = [:]
    private var client: GotifyAPI?
    private var work: [String: Task<Void, Never>] = [:]
    private var checked: [Int64: UInt64] = [:]
    @Published private var revision: UInt64 = 0

    init(directory: URL) {
        disk = IconCache(directory: directory)
        images.countLimit = 64
        images.totalCostLimit = 4 * 1024 * 1024
    }

    func update(_ apps: [Application], client: GotifyAPI?) {
        paths = apps.reduce(into: [:]) { if !$1.image.isEmpty { $0[$1.id] = $1.image } }
        self.client = client
        checked.removeAll()
        revision &+= 1
    }

    func clear() async throws {
        update([], client: nil)
        for task in work.values { task.cancel() }
        images.removeAllObjects()
        try await disk.clear()
    }

    func requestID(_ id: Int64) -> String { "\(revision):\(id)" }

    func image(_ id: Int64) -> NSImage? {
        guard let path = paths[id] else { return nil }
        return images.object(forKey: "\(id):\(path)" as NSString)
    }

    func load(_ id: Int64) async {
        guard let path = paths[id] else { return }
        let version = revision
        let request = requestID(id)
        while work.count >= 8, work[request] == nil, let next = work.values.first {
            await next.value
            guard !Task.isCancelled, version == revision else { return }
        }
        guard !Task.isCancelled, version == revision else { return }
        if let active = work[request] { await active.value; return }
        if checked[id] == version && image(id) != nil { return }
        let task = Task {
            defer { work[request] = nil }
            let key = "\(id):\(path)"
            let scope = await disk.scope()
            guard version == revision else { return }
            if image(id) == nil, let data = try? await disk.read(key: key, scope: scope), version == revision {
                display(data, key: key)
            }
            guard version == revision, let client,
                  let data = try? await client.imageData(path: path), version == revision else { return }
            guard display(data, key: key) else { return }
            checked[id] = version
            try? await disk.write(data, key: key, scope: scope)
        }
        work[request] = task
        await task.value
    }

    @discardableResult private func display(_ data: Data, key: String) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary) else { return false }
        objectWillChange.send()
        images.setObject(NSImage(cgImage: image, size: NSSize(width: 32, height: 32)), forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return true
    }
}
