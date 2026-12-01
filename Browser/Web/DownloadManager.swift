import Foundation
import WebKit
import Combine

@MainActor
final class DownloadItem: ObservableObject, Identifiable {
    enum State: Equatable { case running, finished, failed(String) }
    let id = UUID()
    @Published var filename: String
    @Published var progress: Double = 0
    @Published var state: State = .running
    var localURL: URL?
    weak var download: WKDownload?
    var bag = Set<AnyCancellable>()
    let started = Date()

    init(filename: String) { self.filename = filename }

    var sizeText: String {
        guard let url = localURL, let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

@MainActor
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()
    @Published private(set) var items: [DownloadItem] = []
    @Published var lastFinished: DownloadItem?

    static var folder: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    override private init() {
        super.init()
        // Show files already downloaded in earlier sessions.
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        items = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }.map { url in
            let item = DownloadItem(filename: url.lastPathComponent)
            item.localURL = url; item.progress = 1; item.state = .finished
            return item
        }
    }

    func attach(_ download: WKDownload) {
        download.delegate = self
        let item = DownloadItem(filename: download.originalRequest?.url?.lastPathComponent ?? "Download")
        item.download = download
        download.progress.publisher(for: \.fractionCompleted).receive(on: DispatchQueue.main)
            .sink { [weak item] p in item?.progress = p }.store(in: &item.bag)
        items.insert(item, at: 0)
    }

    private func item(for download: WKDownload) -> DownloadItem? { items.first { $0.download === download } }

    func delete(_ item: DownloadItem) {
        item.download?.cancel { _ in }
        if let url = item.localURL { try? FileManager.default.removeItem(at: url) }
        items.removeAll { $0.id == item.id }
    }

    func cancel(_ item: DownloadItem) {
        item.download?.cancel { _ in }
        item.state = .failed("Cancelled")
    }

    static func uniqueURL(for filename: String) -> URL {
        let clean = filename.replacingOccurrences(of: "/", with: "_").isEmpty ? "Download" : filename.replacingOccurrences(of: "/", with: "_")
        var url = folder.appendingPathComponent(clean)
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)")
            n += 1
        }
        return url
    }
}

extension DownloadManager: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let url = Self.uniqueURL(for: suggestedFilename)
        if let item = item(for: download) {
            item.filename = url.lastPathComponent
            item.localURL = url
        }
        completionHandler(url)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        item.progress = 1
        item.state = .finished
        lastFinished = item
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        item(for: download)?.state = .failed(error.localizedDescription)
    }
}
