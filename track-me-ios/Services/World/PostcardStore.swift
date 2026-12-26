import UIKit

// TASK-458 / SCOPE_1.9.8 §16: what Postcards keep on the device, and nothing more: which
// postcards were seen, the date each was first unlocked here, and the pictures the world drew.
// Unlocks themselves are derived from progress (`Postcards.derive`), never stored.
struct PostcardStore {
    static let seenKey = "postcards.seen_ids"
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

    func picture(_ id: String) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL(id)), data.count <= WorldFrameCache.maxBytes else { return nil }
        return UIImage(data: data)
    }
}
