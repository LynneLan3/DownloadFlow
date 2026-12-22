import Foundation

enum DownloadKind {
    case archive
    case file
    case failedArchive(String)
}

/// One detected download shown as a section in the floating panel.
final class DownloadItem {
    let id = UUID()
    let url: URL
    let name: String
    let size: UInt64
    let ext: String
    let addedAt = Date()

    var kind: DownloadKind
    var archive: ZipArchive?
    var entries: [ZipEntry] = []
    var selected: Set<Int> = []
    var archiveID: String = ""

    init(url: URL, size: UInt64) {
        self.url = url
        self.name = url.lastPathComponent
        self.size = size
        self.ext = url.pathExtension.lowercased()
        self.kind = .file
    }

    var isZipCandidate: Bool {
        ext == "zip" || ext == "zipx"
    }

    var selectionIsEmpty: Bool { selected.isEmpty }
}
