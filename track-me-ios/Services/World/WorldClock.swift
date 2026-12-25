import Foundation

// TASK-456 (1.9.8 spike): what the host passes to `setSeason` and `setTime` (SCOPE_1.9.8 §4).
// The country comes from the phone's region setting, else its time zone. Never from location:
// 1.9.8 adds no permission and no data type (§9). The world maps country × month to a season.
enum WorldClock {
    /// Used when neither the region nor the time zone names a country. The world gives any
    /// country without its own season table (IN, BR, PH, ID) the same northern seasons.
    static let defaultCountry = "US"

    /// Time zones of the launch markets, for a phone with no region set.
    static let countryByTimeZone: [String: String] = [
        "Asia/Kolkata": "IN", "Asia/Calcutta": "IN",
        "Asia/Manila": "PH",
        "Asia/Jakarta": "ID", "Asia/Pontianak": "ID", "Asia/Makassar": "ID", "Asia/Jayapura": "ID",
        "Asia/Tokyo": "JP",
        "Europe/Berlin": "DE", "Europe/Busingen": "DE",
        "America/Sao_Paulo": "BR", "America/Bahia": "BR", "America/Fortaleza": "BR", "America/Recife": "BR",
        "America/Belem": "BR", "America/Maceio": "BR", "America/Araguaina": "BR", "America/Manaus": "BR",
        "America/Cuiaba": "BR", "America/Campo_Grande": "BR", "America/Porto_Velho": "BR",
        "America/Boa_Vista": "BR", "America/Rio_Branco": "BR", "America/Eirunepe": "BR",
        "America/Santarem": "BR", "America/Noronha": "BR",
        "America/New_York": "US", "America/Chicago": "US", "America/Denver": "US", "America/Phoenix": "US",
        "America/Los_Angeles": "US", "America/Anchorage": "US", "Pacific/Honolulu": "US",
    ]

    static func country(region: String?, timeZone: TimeZone) -> String {
        if let region, region.count == 2, region.allSatisfy({ $0.isASCII && $0.isLetter }) {
            return region.uppercased()
        }
        return countryByTimeZone[timeZone.identifier] ?? defaultCountry
    }

    /// `setSeason` for the phone's country and the current month (0–11).
    static func season(now: Date, locale: Locale = .current, calendar: Calendar = .current) -> WorldCommand {
        let month = calendar.component(.month, from: now) - 1
        return .setSeason(country: country(region: locale.region?.identifier, timeZone: calendar.timeZone), month: month)
    }

    /// `setTime` with the local hour as a fraction, 0–24.
    static func time(now: Date, calendar: Calendar = .current) -> WorldCommand {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        return .setTime(hour: Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60)
    }
}
