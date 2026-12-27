import CoreLocation
import Foundation

/// A recap trip's place, at city level only (SCOPE_1.9.8 §13): never a street, never coordinates.
nonisolated struct RecapPlace: Equatable {
    let city: String?
    let countryCode: String?
    let countryName: String?

    static let unknown = RecapPlace(city: nil, countryCode: nil, countryName: nil)

    /// The country's flag for the outro, or "" when there's no valid two-letter code.
    var flag: String { RecapPlaceResolver.flagEmoji(countryCode) }

    /// The destination pill: the city, else the trip's short date. Never "Unknown".
    func pillText(tripStart: Date, localeCode: String, calendar: Calendar = .current) -> String {
        if let city, !city.isEmpty { return city }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: localeCode)
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        // Android's "EEE d MMM", in each language's own order.
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return formatter.string(from: tripStart)
    }
}

/// The placemark fields the resolver may read. No street, no name, no postcode.
nonisolated struct RecapPlaceParts: Sendable {
    let locality: String?
    let subAdministrativeArea: String?
    let administrativeArea: String?
    let isoCountryCode: String?
    let country: String?
}

/// Place names for recap trips (SCOPE_1.9.8 §13, gate choice (a)): Apple's geocoder on points
/// rounded to about 1 km, so an exact position never leaves the phone, in the app's language, with
/// a cache of its own. Mirrors Android's `RecapPlaceResolver` (And #87): the same rounding, the
/// same city fields in the same order, the same 2.5 s limit.
///
/// Apple rate-limits reverse geocoding, so callers resolve one trip at a time.
final class RecapPlaceResolver {
    typealias Lookup = (CLLocation, Locale) async -> RecapPlaceParts?

    static let cacheSuiteName = "in.shvms.trackme.recap-place-cache"
    static let defaultTimeoutSeconds: Double = 2.5

    private let defaults: UserDefaults
    private let timeoutSeconds: Double
    private let lookup: Lookup

    init(defaults: UserDefaults = UserDefaults(suiteName: RecapPlaceResolver.cacheSuiteName) ?? .standard,
         timeoutSeconds: Double = RecapPlaceResolver.defaultTimeoutSeconds,
         lookup: @escaping Lookup = RecapPlaceResolver.appleGeocoder) {
        self.defaults = defaults
        self.timeoutSeconds = timeoutSeconds
        self.lookup = lookup
    }

    /// The place for a point, or `.unknown` when the point is missing, the lookup fails or it runs
    /// past the time limit. A failure isn't cached, so the next recap tries again.
    /// `localeCode` defaults to the app's language.
    func resolve(_ coordinate: CLLocationCoordinate2D?, localeCode: String? = nil) async -> RecapPlace {
        guard let coordinate, coordinate.latitude.isFinite, coordinate.longitude.isFinite,
              CLLocationCoordinate2DIsValid(coordinate) else { return .unknown }
        let localeCode = localeCode ?? LocalizationHelper.selectedLanguageCode
        let latitude = Self.roundedToAboutOneKm(coordinate.latitude)
        let longitude = Self.roundedToAboutOneKm(coordinate.longitude)
        let key = Self.cacheKey(localeCode, latitude, longitude)
        if let cached = read(key) { return cached }

        let locale = Locale(identifier: localeCode)
        let lookup = self.lookup
        let location = CLLocation(latitude: latitude, longitude: longitude)
        guard let parts = await Self.withTimeout(timeoutSeconds, { await lookup(location, locale) }) else { return .unknown }
        let place = Self.place(from: parts, locale: locale)
        if place.city != nil || place.countryCode != nil { write(place, key) }
        return place
    }

    // MARK: - Pure parts

    /// 0.01°, about 1.1 km at the equator. Rounds half up, as Android's `roundToLong` does.
    nonisolated static func roundedToAboutOneKm(_ degrees: Double) -> Double {
        (degrees * 100 + 0.5).rounded(.down) / 100
    }

    nonisolated static func cacheKey(_ localeCode: String, _ latitude: Double, _ longitude: Double) -> String {
        String(format: "%@_%.2f_%.2f", localeCode, latitude, longitude)
    }

    nonisolated static func place(from parts: RecapPlaceParts, locale: Locale) -> RecapPlace {
        func clean(_ s: String?) -> String? {
            guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
            return t
        }
        let city = [parts.locality, parts.subAdministrativeArea, parts.administrativeArea].lazy.compactMap(clean).first
        let code = clean(parts.isoCountryCode)?.uppercased()
        let validCode = code.flatMap { $0.count == 2 && $0.allSatisfy { ("A"..."Z").contains($0) } ? $0 : nil }
        let name = validCode.flatMap { locale.localizedString(forRegionCode: $0) }.flatMap(clean) ?? clean(parts.country)
        return RecapPlace(city: city, countryCode: validCode, countryName: name)
    }

    nonisolated static func flagEmoji(_ countryCode: String?) -> String {
        guard let code = countryCode?.uppercased(), code.count == 2 else { return "" }
        var flag = ""
        for scalar in code.unicodeScalars {
            guard ("A"..."Z").contains(scalar), let regional = Unicode.Scalar(0x1F1E6 + scalar.value - 65) else { return "" }
            flag.unicodeScalars.append(regional)
        }
        return flag
    }

    // MARK: - Cache

    private func read(_ key: String) -> RecapPlace? {
        guard let fields = defaults.stringArray(forKey: key), fields.count == 3 else { return nil }
        func value(_ s: String) -> String? { s.isEmpty ? nil : s }
        return RecapPlace(city: value(fields[0]), countryCode: value(fields[1]), countryName: value(fields[2]))
    }

    private func write(_ place: RecapPlace, _ key: String) {
        defaults.set([place.city ?? "", place.countryCode ?? "", place.countryName ?? ""], forKey: key)
    }

    // MARK: - Lookup

    /// Apple's geocoder, mapped into the fields the resolver may read. Nil when offline or on error.
    static func appleGeocoder(_ location: CLLocation, _ locale: Locale) async -> RecapPlaceParts? {
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: locale).first else {
            return nil
        }
        return RecapPlaceParts(locality: placemark.locality, subAdministrativeArea: placemark.subAdministrativeArea,
                               administrativeArea: placemark.administrativeArea,
                               isoCountryCode: placemark.isoCountryCode, country: placemark.country)
    }

    /// The operation's result, or nil if it takes longer than `seconds`. The operation is
    /// cancelled when time runs out.
    static func withTimeout<T: Sendable>(_ seconds: Double, _ operation: @escaping () async -> T?) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let once = RecapOnce()
            let work = Task {
                let value = await operation()
                if once.claim() { continuation.resume(returning: value) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                if once.claim() {
                    work.cancel()
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

/// Lets exactly one of two racing tasks resume a continuation.
nonisolated final class RecapOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
