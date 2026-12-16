import SwiftUI
import Supabase

/// Navigation tag for the "Log your 2026 games" screen, pushed from the Home
/// prompt and the Daily Trivia result card.
struct LogPastGamesRoute: Hashable {}

private struct MonthGroup: Identifiable {
    let label: String
    var games: [MatchSummary]
    var id: String { label }
}

/// "Log your 2026 games": every 2026 result, filtered to the user's county by
/// default, with one-tap "I was there". Gives new users something to do in
/// the app before the 2027 season starts. Mirrors src/pages/LogPastGames.tsx.
struct LogPastGamesView: View {
    @EnvironmentObject private var auth: AuthViewModel
    @EnvironmentObject private var premium: PremiumStore
    @EnvironmentObject private var supportedCounty: SupportedCountyStore

    @State private var games: [MatchSummary] = []
    /// match id -> attendance row id, for the user's own check-ins.
    @State private var attendance: [UUID: UUID] = [:]
    @State private var onlyMyCounty = true
    @State private var isLoading = true
    @State private var busyId: UUID?
    @State private var totalLogged = 0
    @State private var bonusCredits = 0
    @State private var message: String?
    @State private var showingPaywall = false

    private static let seasonStart: Date = {
        var c = DateComponents()
        c.year = 2026; c.month = 1; c.day = 1
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c)!
    }()

    private var freeLimit: Int { MatchService.freeMatchLimit + bonusCredits }
    private var freeLeft: Int { max(0, freeLimit - totalLogged) }
    private var atLimit: Bool { !premium.isPremium && freeLeft == 0 }

    private var shown: [MatchSummary] {
        let sorted = games.sorted { ($0.playedAt ?? .distantPast) > ($1.playedAt ?? .distantPast) }
        guard onlyMyCounty, let county = supportedCounty.countyName else { return sorted }
        return sorted.filter { $0.homeName == county || $0.awayName == county }
    }

    private var months: [MonthGroup] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_IE")
        f.dateFormat = "MMMM yyyy"
        var groups: [MonthGroup] = []
        for game in shown {
            let label = game.playedAt.map(f.string(from:)) ?? "Date unavailable"
            if let last = groups.indices.last, groups[last].label == label {
                groups[last].games.append(game)
            } else {
                groups.append(MonthGroup(label: label, games: [game]))
            }
        }
        return groups
    }

    private var loggedThisSeason: Int {
        games.filter { attendance[$0.id] != nil }.count
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Were you there? Tap “I was there” on every game you went to this year — they go straight into your record, grounds and achievements.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("\(loggedThisSeason) \(loggedThisSeason == 1 ? "game" : "games") logged from 2026")
                        .font(.headline)
                    if !premium.isPremium {
                        Text(freeLeft > 0 ? "\(freeLeft) of \(freeLimit) free logs left · Premium = unlimited" : "Free logs used · Premium = unlimited")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .gaelCard(cornerRadius: 14)

                if let county = supportedCounty.countyName {
                    Picker("Games", selection: $onlyMyCounty) {
                        Text("\(county) games").tag(true)
                        Text("All counties").tag(false)
                    }
                    .pickerStyle(.segmented)
                }

                if atLimit {
                    Button { showingPaywall = true } label: {
                        HStack {
                            Text("🔒 You've used your free logs — go Premium or watch a video for one more")
                                .font(.footnote.bold())
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .padding(10)
                        .background(Color.brandGold.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                if let message {
                    Text(message).font(.caption.bold()).foregroundStyle(.brandGreenLight)
                }

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                } else if shown.isEmpty {
                    Text("No 2026 games found.")
                        .foregroundStyle(.secondary)
                        .padding(.top, 30)
                } else {
                    ForEach(months) { group in
                        Text(group.label).font(.title3.bold()).padding(.top, 6)
                        ForEach(group.games) { game in
                            row(game)
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Log your 2026 games")
        .navigationBarTitleDisplayMode(.inline)
        .countyBackground(supportedCounty.countyName)
        .task { await load() }
        .sheet(isPresented: $showingPaywall, onDismiss: { Task { await refreshCounts() } }) {
            PremiumPaywallView(reason: "You've reached the free match limit. Upgrade to log more.", showsAdReward: true)
        }
    }

    @ViewBuilder
    private func row(_ game: MatchSummary) -> some View {
        let logged = attendance[game.id] != nil
        HStack(spacing: 12) {
            NavigationLink(value: MatchRoute(id: game.id)) {
                VStack(alignment: .leading, spacing: 3) {
                    Text([game.playedAt.map(Formatting.shortDate), game.competition].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("\(game.homeName) \(game.homeScore ?? "") – \(game.awayScore ?? "") \(game.awayName)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    if let ground = game.groundName {
                        Text(ground).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if logged {
                Button("✓ Logged") { Task { await undo(game) } }
                    .buttonStyle(.bordered)
                    .font(.caption.bold())
                    .disabled(busyId == game.id)
            } else {
                Button("I was there") { Task { await log(game) } }
                    .buttonStyle(.borderedProminent)
                    .tint(.brandGreen)
                    .font(.caption.bold())
                    .disabled(busyId == game.id || atLimit)
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(logged ? Color.brandGreenLight.opacity(0.08) : Color(.secondarySystemBackground))
        }
    }

    private func load() async {
        guard let userId = auth.userId else {
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        do {
            let rows: [Match] = try await Supa.client
                .from("matches")
                .select()
                .gte("played_at", value: formatter.string(from: Self.seasonStart))
                .lt("played_at", value: formatter.string(from: Date()))
                .order("played_at", ascending: false)
                .limit(1000)
                .execute()
                .value
            games = try await MatchService.resolveSummaries(rows.filter(\.hasScore))
            let mine: [UserMatchAttendance] = try await Supa.client
                .from("user_match_attendance")
                .select()
                .eq("user_id", value: userId)
                .execute()
                .value
            attendance = Dictionary(mine.map { ($0.matchId, $0.id) }, uniquingKeysWith: { first, _ in first })
        } catch {
            print("LogPastGames load failed: \(error)")
        }
        await refreshCounts()
    }

    private func refreshCounts() async {
        guard let userId = auth.userId else { return }
        totalLogged = (try? await MatchService.matchCount(userId: userId)) ?? totalLogged
        bonusCredits = (try? await MatchService.fetchAdRewardStatus(userId: userId))?.bonusMatchCredits ?? bonusCredits
    }

    private func log(_ game: MatchSummary) async {
        guard let userId = auth.userId else { return }
        guard !atLimit else {
            showingPaywall = true
            return
        }
        busyId = game.id
        message = nil
        defer { busyId = nil }
        do {
            let evaluation = try await MatchService.checkIn(matchId: game.id, userId: userId)
            let rows: [UserMatchAttendance] = try await Supa.client
                .from("user_match_attendance")
                .select()
                .eq("user_id", value: userId)
                .eq("match_id", value: game.id)
                .execute()
                .value
            if let row = rows.first { attendance[game.id] = row.id }
            if let unlock = evaluation.unlocks.first {
                message = "🏆 Achievement unlocked: \(unlock.title)"
            }
        } catch {
            print("LogPastGames check-in failed: \(error)")
            message = "Couldn't log that game — please try again."
        }
        await refreshCounts()
    }

    private func undo(_ game: MatchSummary) async {
        guard let attendanceId = attendance[game.id] else { return }
        busyId = game.id
        defer { busyId = nil }
        do {
            try await Supa.client.from("user_match_attendance").delete().eq("id", value: attendanceId).execute()
            attendance[game.id] = nil
        } catch {
            print("LogPastGames undo failed: \(error)")
        }
        await refreshCounts()
    }
}
