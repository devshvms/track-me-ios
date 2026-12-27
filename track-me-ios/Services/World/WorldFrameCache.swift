import UIKit

// TASK-456 (1.9.8 spike): the last World frame, kept for Home's first paint (SCOPE_1.9.8 §5:
// within 0.5 s, the frame cached at the previous pause, or the 2.5D image on first launch).
// One file per app language, so a frame with another language's place labels never shows.
struct WorldFrameCache {
    /// A full-screen frame is well under this; anything bigger isn't a frame the world made.
    static let maxBytes = 6 * 1024 * 1024

    let directory: URL

    init(directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("World", isDirectory: true)) {
        self.directory = directory
    }

    func fileURL(lang: String) -> URL {
        let safe = lang.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return directory.appendingPathComponent("last-frame-\(safe.isEmpty ? "default" : safe).img")
    }

    /// The bytes of a `data:image/png` or `data:image/jpeg` base64 URL, as `snapshot` returns.
    static func imageData(fromDataURL dataURL: String) -> Data? {
        let prefixes = ["data:image/png;base64,", "data:image/jpeg;base64,"]
        guard let prefix = prefixes.first(where: { dataURL.hasPrefix($0) }) else { return nil }
        let payload = dataURL.dropFirst(prefix.count)
        // Base64 grows bytes by 4/3; reject before decoding anything oversized.
        guard payload.count <= maxBytes / 3 * 4 + 4,
              let data = Data(base64Encoded: String(payload)), !data.isEmpty, data.count <= maxBytes else { return nil }
        return data
    }

    @discardableResult
    func save(dataURL: String, lang: String) -> Bool {
        guard let data = Self.imageData(fromDataURL: dataURL), UIImage(data: data) != nil else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(lang: lang), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    func load(lang: String) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL(lang: lang)), data.count <= Self.maxBytes else { return nil }
        return UIImage(data: data)
    }
}
