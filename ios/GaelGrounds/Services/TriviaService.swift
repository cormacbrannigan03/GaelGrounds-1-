import Foundation
import Supabase

/// Daily Trivia: 5 questions a day, the same 5 for everyone, one attempt per
/// user per day (midnight Irish time). Question choice, scoring and the
/// once-a-day rule all live server-side
/// (supabase/migrations/20261215120000_daily_trivia.sql); correct answers
/// only come back once today's attempt has been submitted. Mirrors
/// src/lib/trivia.ts on the website.
struct TriviaQuestion: Decodable, Identifiable {
    let id: UUID
    let category: String
    let question: String
    let options: [String]
    /// nil until the user has played today.
    var correctIndex: Int?

    var categoryLabel: String {
        switch category {
        case "football": return "Football"
        case "hurling": return "Hurling"
        case "history": return "History"
        case "rules": return "Rules"
        case "legends": return "Legends"
        case "counties": return "Counties"
        case "grounds": return "Grounds"
        case "competitions": return "Competitions"
        case "ladies_camogie": return "Ladies & Camogie"
        default: return category.capitalized
        }
    }
}

struct TriviaAttempt: Decodable {
    let answers: [Int]
    let score: Int
    let total: Int
}

struct DailyTrivia: Decodable {
    let quizDate: String
    var questions: [TriviaQuestion]
    var attempt: TriviaAttempt?
}

struct TriviaResult: Decodable {
    let quizDate: String
    let score: Int
    let total: Int
    let answers: [Int]
    let correct: [Int]
}

enum TriviaPeriod: String {
    case daily
    case weekly
    case allTime = "all_time"
}

struct TriviaLeaderboardRow: Decodable, Identifiable {
    let userId: UUID
    let displayName: String
    let points: Int
    let quizzesPlayed: Int
    let perfectScores: Int

    var id: UUID { userId }
}

enum TriviaService {
    struct AlreadyPlayedError: Error {}

    static func fetchToday() async throws -> DailyTrivia {
        try await Supa.client
            .rpc("get_daily_trivia")
            .execute()
            .value
    }

    static func submit(quizDate: String, answers: [Int]) async throws -> TriviaResult {
        struct Params: Encodable {
            let pQuizDate: String
            let pAnswers: [Int]
        }
        do {
            return try await Supa.client
                .rpc("submit_daily_trivia", params: Params(pQuizDate: quizDate, pAnswers: answers))
                .execute()
                .value
        } catch let error as PostgrestError where error.code == "23505" {
            throw AlreadyPlayedError()
        }
    }

    static func leaderboard(_ period: TriviaPeriod) async throws -> [TriviaLeaderboardRow] {
        struct Params: Encodable { let pPeriod: String }
        return try await Supa.client
            .rpc("trivia_leaderboard", params: Params(pPeriod: period.rawValue))
            .execute()
            .value
    }

    /// Today's date in Ireland as 'YYYY-MM-DD' -- the quiz day, matching the
    /// server's trivia_today().
    static func irishToday(now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Europe/Dublin")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now)
    }

    /// Seconds until the next quiz unlocks at midnight Irish time.
    static func secondsUntilNextQuiz(now: Date = Date()) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Dublin") ?? .current
        let startOfToday = calendar.startOfDay(for: now)
        guard let next = calendar.date(byAdding: .day, value: 1, to: startOfToday) else { return 0 }
        return max(0, Int(next.timeIntervalSince(now)))
    }

    static let shareURL = "https://app.gaelgrounds.ie"

    /// Wordle-style share text: one square per question, no answers given
    /// away. Kept identical to buildShareText() in src/lib/trivia.ts.
    ///
    ///     GaelGrounds Daily Trivia · 15 Dec
    ///     🟩🟥🟩🟩🟩 4/5
    ///     Think you can beat me? https://app.gaelgrounds.ie
    static func shareText(quizDate: String, results: [Bool], score: Int, total: Int) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: "UTC")
        parser.dateFormat = "yyyy-MM-dd"
        let label = DateFormatter()
        label.locale = Locale(identifier: "en_IE")
        label.timeZone = TimeZone(identifier: "UTC")
        label.dateFormat = "d MMM"
        let dateLabel = parser.date(from: quizDate).map(label.string(from:)) ?? quizDate
        let squares = results.map { $0 ? "🟩" : "🟥" }.joined()
        return "GaelGrounds Daily Trivia · \(dateLabel)\n\(squares) \(score)/\(total)\nThink you can beat me? \(shareURL)"
    }

    static func countdownText(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}
