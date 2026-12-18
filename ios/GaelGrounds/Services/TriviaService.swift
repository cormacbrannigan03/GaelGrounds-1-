import Foundation
import Supabase

/// Daily Trivia: 8 questions a day, the same 8 for everyone, one attempt per
/// user per day (midnight Irish time), 15 seconds per question. Question
/// choice, scoring, the clock and the once-a-day rule all live server-side
/// (supabase/migrations/20261215120000_daily_trivia.sql and
/// 20261218090000_daily_trivia_timed_questions.sql). Questions are served one
/// at a time; correct answers only come back once the quiz is finished.
/// Mirrors src/lib/trivia.ts on the website.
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
    /// Chosen option per question; -1 means the clock ran out.
    let answers: [Int]
    let score: Int
    let total: Int
}

struct DailyTrivia: Decodable {
    let quizDate: String
    var questions: [TriviaQuestion]
    var attempt: TriviaAttempt?
}

/// The quiz as the server sees it: "not_started", "in_progress" (with the
/// current question and the seconds left on its clock) or "done" (with the
/// full review). Returned by daily_trivia_state / daily_trivia_answer.
struct TriviaState: Decodable {
    let state: String
    let quizDate: String
    let total: Int?
    let index: Int?
    let question: TriviaQuestion?
    let secondsLeft: Double?
    let questions: [TriviaQuestion]?
    let attempt: TriviaAttempt?

    var isInProgress: Bool { state == "in_progress" }
    var isDone: Bool { state == "done" }

    /// The finished quiz, for the result/review screen.
    var finished: DailyTrivia? {
        guard isDone, let questions, let attempt else { return nil }
        return DailyTrivia(quizDate: quizDate, questions: questions, attempt: attempt)
    }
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
    /// Seconds allowed per question (the server enforces it).
    static let secondsPerQuestion = 15

    /// Page load (start = false) or "Start today's quiz" (start = true).
    static func state(start: Bool) async throws -> TriviaState {
        struct Params: Encodable { let pStart: Bool }
        return try await Supa.client
            .rpc("daily_trivia_state", params: Params(pStart: start))
            .execute()
            .value
    }

    /// Answer the current question (-1 = ran out of time); returns what's next.
    static func answer(quizDate: String, index: Int, choice: Int) async throws -> TriviaState {
        struct Params: Encodable {
            let pQuizDate: String
            let pIndex: Int
            let pChoice: Int
        }
        return try await Supa.client
            .rpc("daily_trivia_answer", params: Params(pQuizDate: quizDate, pIndex: index, pChoice: choice))
            .execute()
            .value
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

// MARK: - Quiz leagues

/// FPL-style quiz leagues: private (join with the 6-character code / invite
/// link) or public (listed under "Browse public"), each with its own Daily
/// Trivia table. Rules live in the database RPCs
/// (supabase/migrations/20261216010000_quiz_leagues.sql); mirrors
/// src/lib/quizLeagues.ts on the website.
struct QuizLeague: Decodable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let joinCode: String
    let memberCount: Int
    let isOwner: Bool
    let isPublic: Bool

    var inviteURL: URL {
        URL(string: "https://app.gaelgrounds.ie/leagues?join=\(joinCode)")!
    }
}

struct PublicQuizLeague: Decodable, Identifiable {
    let id: UUID
    let name: String
    let memberCount: Int
    let isMember: Bool
}

struct QuizLeagueRef: Decodable {
    let id: UUID
    let name: String
    let joinCode: String
}

extension Notification.Name {
    /// Posted on the main thread after the user creates, joins, leaves or
    /// deletes a quiz league, so other screens (e.g. the Daily Trivia card's
    /// "create or join a league" prompt) can refresh.
    static let quizLeagueMembershipChanged = Notification.Name("QuizLeagueMembershipChanged")
    /// Asks MainTabView to switch to the Leagues tab.
    static let openQuizLeaguesTab = Notification.Name("OpenQuizLeaguesTab")
}

enum QuizLeagueService {
    private struct LeagueIdParams: Encodable { let pLeagueId: UUID }

    @MainActor
    private static func notifyMembershipChanged() {
        NotificationCenter.default.post(name: .quizLeagueMembershipChanged, object: nil)
    }

    /// Our own RPC errors are written for people; anything else gets a fallback.
    static func message(_ error: Error, fallback: String) -> String {
        if let e = error as? PostgrestError,
           e.message.range(of: "league|code|characters|choose|creator|member|full|private",
                           options: [.regularExpression, .caseInsensitive]) != nil {
            return e.message
        }
        return fallback
    }

    static func myLeagues() async throws -> [QuizLeague] {
        try await Supa.client.rpc("my_quiz_leagues").execute().value
    }

    static func create(name: String, isPublic: Bool) async throws -> QuizLeagueRef {
        struct Params: Encodable { let pName: String; let pIsPublic: Bool }
        let ref: QuizLeagueRef = try await Supa.client
            .rpc("create_quiz_league", params: Params(pName: name, pIsPublic: isPublic))
            .execute()
            .value
        await notifyMembershipChanged()
        return ref
    }

    static func join(code: String) async throws -> QuizLeagueRef {
        struct Params: Encodable { let pCode: String }
        let ref: QuizLeagueRef = try await Supa.client
            .rpc("join_quiz_league", params: Params(pCode: code))
            .execute()
            .value
        await notifyMembershipChanged()
        return ref
    }

    static func joinPublic(leagueId: UUID) async throws -> QuizLeagueRef {
        let ref: QuizLeagueRef = try await Supa.client
            .rpc("join_public_quiz_league", params: LeagueIdParams(pLeagueId: leagueId))
            .execute()
            .value
        await notifyMembershipChanged()
        return ref
    }

    static func browse(search: String) async throws -> [PublicQuizLeague] {
        struct Params: Encodable { let pSearch: String }
        return try await Supa.client
            .rpc("browse_public_quiz_leagues", params: Params(pSearch: search))
            .execute()
            .value
    }

    static func table(leagueId: UUID, period: TriviaPeriod) async throws -> [TriviaLeaderboardRow] {
        struct Params: Encodable { let pLeagueId: UUID; let pPeriod: String }
        return try await Supa.client
            .rpc("quiz_league_table", params: Params(pLeagueId: leagueId, pPeriod: period.rawValue))
            .execute()
            .value
    }

    static func leave(leagueId: UUID) async throws {
        try await Supa.client.rpc("leave_quiz_league", params: LeagueIdParams(pLeagueId: leagueId)).execute()
        await notifyMembershipChanged()
    }

    static func delete(leagueId: UUID) async throws {
        try await Supa.client.rpc("delete_quiz_league", params: LeagueIdParams(pLeagueId: leagueId)).execute()
        await notifyMembershipChanged()
    }

    static func setPublic(leagueId: UUID, isPublic: Bool) async throws {
        struct Params: Encodable { let pLeagueId: UUID; let pIsPublic: Bool }
        try await Supa.client
            .rpc("set_quiz_league_public", params: Params(pLeagueId: leagueId, pIsPublic: isPublic))
            .execute()
    }

    static func report(leagueId: UUID) async throws {
        struct Params: Encodable { let pLeagueId: UUID; let pReason: String }
        try await Supa.client
            .rpc("report_quiz_league", params: Params(pLeagueId: leagueId, pReason: "Reported from the iOS app"))
            .execute()
    }
}
