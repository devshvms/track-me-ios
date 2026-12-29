import UIKit

// TASK-458 / SCOPE_1.9.8 §16: what Postcards keep on the device, and nothing more: which
// postcards were seen, the date each was first unlocked here, and the pictures the world drew.
// Unlocks themselves are derived from progress (`Postcards.derive`), never stored.
struct PostcardStore {
    static let seenKey = "postcards.seen_ids"
    static let seenSeededKey = "postcards.seen_seeded"
    static let datePrefix = "postcards.date."
    static let didChangeNotification = Notification.Name("in.shvms.trackme.postcardsDidChange")

    let defaults: UserDefaults
    let directory: URL

    init(
        defaults: UserDefaults = .standard,
        directory: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Postcards", isDirectory: true)
    ) {
        self.defaults = defaults
        self.directory = directory
    }

    func seenIds() -> Set<String> {
        Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
    }

    /// The first time postcards show, every postcard already unlocked except the newest is marked
    /// seen, so a rider who rode before postcards existed gets one "New", not a backlog (Product
    /// 28 Dec, as Android #118). Runs once; true if it marked any.
    @discardableResult
    func seedSeenIfNeeded(checkpoints: [WorldCatalog.Checkpoint], progressMinutes: Double) -> Bool {
        guard !defaults.bool(forKey: Self.seenSeededKey) else { return false }
        defaults.set(true, forKey: Self.seenSeededKey)
        let minutes = progressMinutes.isFinite && progressMinutes > 0 ? progressMinutes : 0
        let older = checkpoints.filter { $0.minutes <= minutes }.map(\.id).dropLast()
        var seen = seenIds()
        let before = seen.count
        seen.formUnion(older)
        guard seen.count != before else { return false }
        defaults.set(seen.sorted(), forKey: Self.seenKey)
        return true
    }

    func markSeen(_ id: String) {
        var seen = seenIds()
        guard seen.insert(id).inserted else { return }
        defaults.set(seen.sorted(), forKey: Self.seenKey)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    func unlockDates() -> [String: Date] {
        var dates: [String: Date] = [:]
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(Self.datePrefix) {
            if let date = value as? Date { dates[String(key.dropFirst(Self.datePrefix.count))] = date }
        }
        return dates
    }

    /// Keeps the first date only: crossing again (or deriving again) never moves it.
    func recordUnlockIfAbsent(_ id: String, at date: Date) {
        let key = Self.datePrefix + id
        guard defaults.object(forKey: key) == nil else { return }
        defaults.set(date, forKey: key)
    }

    /// The world's minutes, floored as `setProgress` gets them, so a postcard unlocks exactly when
    /// the world shows the place passed.
    static func worldMinutes(gamificationMillis: Int64) -> Double {
        Double(max(0, gamificationMillis) / 60_000)
    }

    static let lastMinutesKey = "postcards.last_minutes"

    /// More than a day of moving can't come from one trip: a jump this big is a restore (a new
    /// phone, a reinstall syncing back), so it moves the marker without dating anything.
    static let maxDatedJumpMinutes: Double = 1_440

    /// Dates the checkpoints crossed since the last call, with `now`. The first call only remembers
    /// where progress stands: postcards unlocked before 1.9.8 show no date rather than a wrong one.
    /// Returns the ids it dated.
    @discardableResult
    func noteProgress(minutes: Double, checkpoints: [WorldCatalog.Checkpoint], now: Date = .now) -> [String] {
        guard minutes.isFinite, minutes >= 0 else { return [] }
        defer { defaults.set(minutes, forKey: Self.lastMinutesKey) }
        guard defaults.object(forKey: Self.lastMinutesKey) != nil else { return [] }
        let last = defaults.double(forKey: Self.lastMinutesKey)
        guard minutes > last, minutes - last <= Self.maxDatedJumpMinutes else { return [] }
        let crossed = checkpoints.filter { $0.minutes > last && $0.minutes <= minutes }.map(\.id)
        crossed.forEach { recordUnlockIfAbsent($0, at: now) }
        if !crossed.isEmpty { NotificationCenter.default.post(name: Self.didChangeNotification, object: nil) }
        return crossed
    }

    // MARK: Pictures

    func fileURL(_ id: String) -> URL {
        let safe = id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return directory.appendingPathComponent("\(safe.isEmpty ? "unknown" : safe).png")
    }

    func hasPicture(_ id: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(id).path)
    }

    /// Saves the world's `snapshot` data URL for this checkpoint. False if it isn't a picture.
    @discardableResult
    func savePicture(dataURL: String, for id: String) -> Bool {
        guard let data = WorldFrameCache.imageData(fromDataURL: dataURL), UIImage(data: data) != nil else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(id), options: [.atomic])
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
            return true
        } catch {
            return false
        }
    }

    /// The picture the live world drew for `id`, else its bundled picture; never another place's
    /// frame (Product 28 Dec: a postcard showed the starting city).
    func pictureOrBundled(_ id: String) -> UIImage? {
        picture(id) ?? Self.bundledPicture(id)
    }

    /// The checkpoint's pre-rendered picture (track-me-web `world/fallback/checkpoints/`, Web #35;
    /// the same files as Android's). The app bundles resources flat, so look in both places.
    static func bundledPicture(_ id: String, bundle: Bundle = .main) -> UIImage? {
        bundledPictureURL(id, bundle: bundle).flatMap { UIImage(contentsOfFile: $0.path) }
    }

    static func bundledPictureURL(_ id: String, bundle: Bundle = .main) -> URL? {
        guard !id.isEmpty, !id.contains("/"), !id.contains("..") else { return nil }
        return bundle.url(forResource: id, withExtension: "webp", subdirectory: "checkpoints")
            ?? bundle.url(forResource: id, withExtension: "webp")
    }

    func picture(_ id: String) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL(id)), data.count <= WorldFrameCache.maxBytes else { return nil }
        return UIImage(data: data)
    }
}
