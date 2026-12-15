import Foundation

enum Formatting {
    static let matchDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM yyyy, HH:mm"
        f.locale = Locale(identifier: "en_IE")
        return f
    }()

    static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        f.locale = Locale(identifier: "en_IE")
        return f
    }()

    static func matchDate(_ date: Date) -> String {
        matchDateFormatter.string(from: date)
    }

    static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }
}

/// Fixtures can be announced with a day but no throw-in time yet: those rows
/// have `match_date` set and `played_at` null. They still belong in the
/// upcoming lists ("Sat 23 Jan · Time TBC") until their day has passed in
/// Ireland. Same rules as isUpcomingFixture/fixtureSortTime/formatFixtureWhen
/// in src/lib/format.ts on the website.
enum FixtureTiming {
    /// `matchDate` is decoded from a bare 'YYYY-MM-DD' as UTC midnight; the
    /// fixture's day is that calendar day in Ireland.
    static func dayHasEnded(_ matchDate: Date, now: Date = Date()) -> Bool {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        var irish = Calendar(identifier: .gregorian)
        irish.timeZone = TimeZone(identifier: "Europe/Dublin")!
        let day = utc.dateComponents([.year, .month, .day], from: matchDate)
        guard let start = irish.date(from: day),
              let end = irish.date(byAdding: .day, value: 1, to: start) else { return false }
        return now >= end
    }

    /// Ordering key: throw-in, or the end of the fixture's day when the time is TBC.
    static func sortDate(playedAt: Date?, matchDate: Date?) -> Date? {
        playedAt ?? matchDate.map { $0.addingTimeInterval(86_399) }
    }

    private static let dayOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE d MMM yyyy"
        f.locale = Locale(identifier: "en_IE")
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    static func whenText(playedAt: Date?, matchDate: Date?) -> String {
        if let playedAt { return Formatting.matchDate(playedAt) }
        if let matchDate { return "\(dayOnlyFormatter.string(from: matchDate)) · Time TBC" }
        return "Date unavailable"
    }
}
