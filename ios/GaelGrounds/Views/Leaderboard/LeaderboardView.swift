import SwiftUI
import Supabase

struct LeaderboardView: View {
    @EnvironmentObject private var auth: AuthViewModel
    @EnvironmentObject private var premium: PremiumStore
    @EnvironmentObject private var supportedCounty: SupportedCountyStore
    @State private var showingPaywall = false

    enum Tab: String, CaseIterable {
        case overall  = "Overall"
        case myCounty = "My County"
        case ulster   = "Ulster"
        case munster  = "Munster"
        case leinster = "Leinster"
        case connacht = "Connacht"
        case bronze   = "Most Bronze"
        case silver   = "Most Silver"
        case gold     = "Top Gold"
        case quizDaily   = "Daily Quiz Leader"
        case quizWeekly  = "Weekly Quiz Leader"
        case quizAllTime = "All-Time Quiz Leader"

        var province: Province? {
            switch self {
            case .overall, .myCounty, .bronze, .silver, .gold,
                 .quizDaily, .quizWeekly, .quizAllTime: return nil
            case .ulster:   return .ulster
            case .munster:  return .munster
            case .leinster: return .leinster
            case .connacht: return .connacht
            }
        }

        var tier: AchievementTier? {
            switch self {
            case .bronze: return .bronze
            case .silver: return .silver
            case .gold: return .gold
            default: return nil
            }
        }

        /// Quiz tabs rank Daily Trivia points (trivia_leaderboard RPC)
        /// instead of match/ground data.
        var quizPeriod: TriviaPeriod? {
            switch self {
            case .quizDaily: return .daily
            case .quizWeekly: return .weekly
            case .quizAllTime: return .allTime
            default: return nil
            }
        }
    }

    enum SortKey: String, CaseIterable {
        case matches = "Matches"
        case grounds = "Grounds"
    }

    enum Scope: String, CaseIterable {
        case everyone = "Everyone"
        case friends  = "Friends"
    }

    // MARK: - Raw fetched data, kept in state so switching the sport filter
    // recomputes `entries` instantly instead of re-querying Supabase --
    // matches leaderboard.ts's fetchLeaderboardRawData()/buildLeaderboardEntries() split.
    private struct RawData {
        var profiles: [UserProfile] = []
        var attendance: [AttendanceRecord] = []
        var visits: [VisitGroundRef] = []
        var matchTeams: [MatchTeamRef] = []
        var countyTeams: [CountyTeamRef] = []
        var counties: [CountyProvinceRef] = []
        var grounds: [GroundCountyRef] = []
        var userAchievements: [UserAchievementRef] = []
        var achievementDefs: [AchievementDefinition] = []
        // A match's own sport, resolved from either participating team --
        // a match has no sport_code column of its own.
        var matchSport: [UUID: SportCode] = [:]
    }

    @State private var raw = RawData()
    @State private var friendIds: Set<UUID> = []
    @State private var supportedCountyId: UUID?
    @State private var supportedCountyName: String?
    @State private var isLoading = true
    @State private var activeTab: Tab     = .overall
    @State private var sortBy:    SortKey = .matches
    @State private var scope:     Scope   = .everyone
    @State private var selectedSport: SportCode?
    @State private var quizRows: [String: [TriviaLeaderboardRow]] = [:]
    @State private var isLoadingQuiz = false
    @State private var quizLoadFailed = false

    private var displayedQuiz: [TriviaLeaderboardRow] {
        guard let period = activeTab.quizPeriod else { return [] }
        let rows = quizRows[period.rawValue] ?? []
        guard scope == .friends else { return rows }
        return rows.filter { $0.userId == auth.userId || friendIds.contains($0.userId) }
    }

    // MARK: - Entries, recomputed from `raw` + `selectedSport`

    private var entries: [LeaderboardEntry] {
        let teamToCounty = Dictionary(uniqueKeysWithValues: raw.countyTeams.map { ($0.id, $0.countyId) })
        let teamSportById = Dictionary(uniqueKeysWithValues: raw.countyTeams.map { ($0.id, $0.sportCode) })
        let countyToProvince = Dictionary(uniqueKeysWithValues: raw.counties.map { ($0.id, $0.province) })
        let matchById = Dictionary(uniqueKeysWithValues: raw.matchTeams.map { ($0.id, $0) })
        let groundCountyById = Dictionary(uniqueKeysWithValues: raw.grounds.map { ($0.id, $0.countyId) })
        let profileById = Dictionary(uniqueKeysWithValues: raw.profiles.map { ($0.id, $0) })

        let attendance = selectedSport == nil
            ? raw.attendance
            : raw.attendance.filter { raw.matchSport[$0.matchId] == selectedSport }

        // Province(s) for each match attended
        var matchProvinces: [UUID: Set<Province>] = [:]
        for m in raw.matchTeams {
            var provs = Set<Province>()
            if let hid = m.homeCountyTeamId, let cid = teamToCounty[hid], let p = countyToProvince[cid] { provs.insert(p) }
            if let aid = m.awayCountyTeamId, let cid = teamToCounty[aid], let p = countyToProvince[cid] { provs.insert(p) }
            matchProvinces[m.id] = provs
        }

        var overallMatchCounts: [UUID: Int] = [:]
        var provinceCounts = Dictionary(uniqueKeysWithValues: Province.allCases.map { ($0, [UUID: Int]()) })
        for a in attendance {
            overallMatchCounts[a.userId, default: 0] += 1
            for p in matchProvinces[a.matchId] ?? [] {
                provinceCounts[p, default: [:]][a.userId, default: 0] += 1
            }
        }

        // Ground counts -- distinct grounds per user, never sport-filtered
        // (a ground visit has no reliable link back to which match/sport it
        // was for).
        var groundIdsByUser: [UUID: Set<UUID>] = [:]
        for v in raw.visits { groundIdsByUser[v.userId, default: []].insert(v.groundId) }
        let groundCounts: [UUID: Int] = groundIdsByUser.mapValues(\.count)

        struct TierKey: Hashable { let userId: UUID; let countyId: UUID; let sportCode: SportCode }
        var homeCountsByUser: [TierKey: Int] = [:]
        var roadCountsByUser: [TierKey: Int] = [:]
        for a in attendance {
            guard let match = matchById[a.matchId],
                  let groundId = match.groundId,
                  let groundCountyId = groundCountyById[groundId] else { continue }
            let participatingTeamIds = [match.homeCountyTeamId, match.awayCountyTeamId].compactMap { $0 }
            for teamId in participatingTeamIds {
                guard let teamCountyId = teamToCounty[teamId], let sportCode = teamSportById[teamId] else { continue }
                let key = TierKey(userId: a.userId, countyId: teamCountyId, sportCode: sportCode)
                if teamCountyId == groundCountyId {
                    homeCountsByUser[key, default: 0] += 1
                } else {
                    roadCountsByUser[key, default: 0] += 1
                }
            }
        }

        let defById = Dictionary(uniqueKeysWithValues: raw.achievementDefs.map { ($0.id, $0) })
        var tierCountsByUser: [UUID: [AchievementTier: Int]] = [:]
        for ua in raw.userAchievements {
            guard let def = defById[ua.achievementId],
                  def.ruleType == "county_home_match" || def.ruleType == "county_away_match",
                  let countyId = def.ruleParams.countyId,
                  let sportCode = def.ruleParams.sportCode else { continue }
            if let selectedSport, sportCode != selectedSport { continue }
            let key = TierKey(userId: ua.userId, countyId: countyId, sportCode: sportCode)
            let count = def.ruleType == "county_home_match" ? (homeCountsByUser[key] ?? 0) : (roadCountsByUser[key] ?? 0)
            let tier = AchievementTier.forHomeMatchCount(count)
            guard tier != .standard else { continue }
            tierCountsByUser[ua.userId, default: [:]][tier, default: 0] += 1
        }

        let allIds = Set(overallMatchCounts.keys).union(groundCounts.keys)

        var supportedCountyMatchCounts: [UUID: Int] = [:]
        for a in attendance {
            guard let supportedCountyId = profileById[a.userId]?.supportedCountyId,
                  let match = matchById[a.matchId] else { continue }
            let participatingTeamIds = [match.homeCountyTeamId, match.awayCountyTeamId].compactMap { $0 }
            let involvesSupportedCounty = participatingTeamIds.contains { teamToCounty[$0] == supportedCountyId }
            if involvesSupportedCounty {
                supportedCountyMatchCounts[a.userId, default: 0] += 1
            }
        }

        return allIds.compactMap { uid in
            guard let profile = profileById[uid], profile.isPremium, profile.leaderboardOptIn else { return nil }
            let provMap = Dictionary(uniqueKeysWithValues: Province.allCases.map { ($0, provinceCounts[$0]?[uid] ?? 0) })
            return LeaderboardEntry(
                id: uid,
                displayName: profile.displayName ?? "Anonymous",
                matchCount: overallMatchCounts[uid] ?? 0,
                groundCount: groundCounts[uid] ?? 0,
                provinceMatchCounts: provMap,
                tierCounts: tierCountsByUser[uid] ?? [:],
                supportedCountyId: profile.supportedCountyId,
                supportedCountyMatchCount: supportedCountyMatchCounts[uid] ?? 0
            )
        }
    }

    private var scoped: [LeaderboardEntry] {
        guard scope == .friends else { return entries }
        return entries.filter { $0.id == auth.userId || friendIds.contains($0.id) }
    }

    private var displayed: [LeaderboardEntry] {
        if activeTab == .myCounty {
            guard let supportedCountyId else { return [] }
            return sortedByCounty(
                scoped.filter { $0.supportedCountyId == supportedCountyId }
            )
        }
        if let province = activeTab.province {
            return scoped
                .filter { ($0.provinceMatchCounts[province] ?? 0) > 0 }
                .sorted { ($0.provinceMatchCounts[province] ?? 0) > ($1.provinceMatchCounts[province] ?? 0) }
        }
        if let tier = activeTab.tier {
            return scoped
                .filter { $0.tierCounts[tier, default: 0] > 0 }
                .sorted { $0.tierCounts[tier, default: 0] > $1.tierCounts[tier, default: 0] }
        }
        return sortedOverall(scoped)
    }

    private func sortedOverall(_ entries: [LeaderboardEntry]) -> [LeaderboardEntry] {
        switch sortBy {
        case .matches:
            return entries.sorted { $0.matchCount != $1.matchCount ? $0.matchCount > $1.matchCount : $0.groundCount > $1.groundCount }
        case .grounds:
            return entries.sorted { $0.groundCount != $1.groundCount ? $0.groundCount > $1.groundCount : $0.matchCount > $1.matchCount }
        }
    }

    // "My County" ranks by matches attended involving that county
    // specifically, not overall match count -- otherwise the tab just
    // filters who appears while still crediting people for matches that
    // had nothing to do with the county they support.
    private func sortedByCounty(_ entries: [LeaderboardEntry]) -> [LeaderboardEntry] {
        switch sortBy {
        case .matches:
            return entries.sorted {
                $0.supportedCountyMatchCount != $1.supportedCountyMatchCount
                    ? $0.supportedCountyMatchCount > $1.supportedCountyMatchCount
                    : $0.groundCount > $1.groundCount
            }
        case .grounds:
            return entries.sorted {
                $0.groundCount != $1.groundCount
                    ? $0.groundCount > $1.groundCount
                    : $0.supportedCountyMatchCount > $1.supportedCountyMatchCount
            }
        }
    }

    /// The Overall / county / quiz tab chips, pinned above the content.
    private var tabStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Button { activeTab = tab } label: {
                        Text(tab == .myCounty ? (supportedCountyName ?? tab.rawValue) : tab.rawValue)
                            .font(.subheadline.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                activeTab == tab
                                    ? Color.brandGreenLight
                                    : Color(.secondarySystemBackground),
                                in: Capsule()
                            )
                            .foregroundStyle(activeTab == tab ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                    .animation(.easeInOut(duration: 0.15), value: activeTab)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
        // Frosted rather than solid, so the county background shows through.
        .background(.ultraThinMaterial)
    }

    var body: some View {
        // The content ScrollView must be the screen's top-level view: that's
        // what lets the large navigation title sit transparently over the
        // county background, as on the other tabs. (With the tab strip
        // stacked above it in a VStack, iOS drew an opaque -- black in dark
        // mode -- navigation bar.) The strip is pinned with safeAreaInset.
        ScrollView {
            VStack(spacing: 14) {
                // Quiz boards list everyone who plays, so the Premium prompt is
                // only for the check-in leaderboards.
                if activeTab.quizPeriod == nil && !premium.isPremium {
                    Button { showingPaywall = true } label: {
                        HStack {
                            Text("Go Premium to appear on the check-in leaderboards")
                                .font(.footnote.bold())
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .padding(10)
                        .background(Color.brandGold.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                if activeTab.quizPeriod == nil {
                    Picker("Sport", selection: $selectedSport) {
                        Text("🏐🏑 Combined").tag(SportCode?.none)
                        Text("Football").tag(SportCode?.some(.gaelicFootball))
                        Text("Hurling").tag(SportCode?.some(.hurling))
                    }
                    .pickerStyle(.segmented)
                }

                Picker("Scope", selection: $scope) {
                    ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                if activeTab == .overall || activeTab == .myCounty {
                    Picker("Sort by", selection: $sortBy) {
                        ForEach(SortKey.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                if let period = activeTab.quizPeriod {
                    quizContent(period)
                } else if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                } else if displayed.isEmpty {
                    Text(emptyMessage)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 40)
                } else {
                    VStack(spacing: 8) {
                        ForEach(Array(displayed.enumerated()), id: \.element.id) { index, entry in
                            NavigationLink(value: FriendProfileRoute(id: entry.id)) {
                                LeaderboardRow(
                                    rank: index + 1,
                                    entry: entry,
                                    tab: activeTab,
                                    sortBy: sortBy,
                                    isCurrentUser: entry.id == auth.userId
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(entry.id == auth.userId)
                        }
                    }
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .top, spacing: 0) { tabStrip }
        .navigationTitle("Leaderboard")
        .navigationDestination(for: FriendProfileRoute.self) { route in
            FriendProfileView(userId: route.id)
        }
        .task { await load() }
        .task(id: activeTab) { await loadQuizIfNeeded() }
        .refreshable {
            await load()
            await loadQuizIfNeeded()
        }
        .countyBackground(supportedCounty.countyName)
        .sheet(isPresented: $showingPaywall) {
            PremiumPaywallView(reason: "Only Premium members appear on the leaderboard.")
        }
    }

    @ViewBuilder
    private func quizContent(_ period: TriviaPeriod) -> some View {
        Text("1 point per correct answer in the Daily Trivia on the Home tab\(period == .weekly ? " · week runs Monday to Sunday" : ""). Everyone who plays appears here — no Premium needed. You can hide yourself in your Profile.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

        if isLoadingQuiz && quizRows[period.rawValue] == nil {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
        } else if quizLoadFailed {
            Text("Couldn't load the quiz leaderboard. Pull to refresh.")
                .foregroundStyle(.secondary)
                .padding(.top, 40)
        } else if displayedQuiz.isEmpty {
            Text(quizEmptyMessage(period))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 40)
        } else {
            VStack(spacing: 8) {
                ForEach(Array(displayedQuiz.enumerated()), id: \.element.id) { index, row in
                    NavigationLink(value: FriendProfileRoute(id: row.userId)) {
                        QuizLeaderboardRow(
                            rank: index + 1,
                            row: row,
                            period: period,
                            isCurrentUser: row.userId == auth.userId
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(row.userId == auth.userId)
                }
            }
        }
    }

    private func quizEmptyMessage(_ period: TriviaPeriod) -> String {
        if scope == .friends && friendIds.isEmpty {
            return "Add some friends to see how you compare against them."
        }
        switch period {
        case .daily: return "Nobody has played today's quiz yet."
        case .weekly: return "No quizzes played this week yet."
        case .allTime: return "No quizzes played yet."
        }
    }

    /// Fetched each time a quiz tab is opened -- the daily board changes all day.
    private func loadQuizIfNeeded() async {
        guard let period = activeTab.quizPeriod else { return }
        isLoadingQuiz = true
        quizLoadFailed = false
        defer { isLoadingQuiz = false }
        do {
            quizRows[period.rawValue] = try await TriviaService.leaderboard(period)
        } catch is CancellationError {
            return
        } catch {
            print("Quiz leaderboard load failed: \(error)")
            quizLoadFailed = quizRows[period.rawValue] == nil
        }
    }

    private var emptyMessage: String {
        if scope == .friends && friendIds.isEmpty {
            return "Add some friends to see how you compare against them."
        }
        if activeTab == .myCounty {
            if let supportedCountyName {
                return "No \(supportedCountyName) supporters have checked in yet."
            }
            return "Choose a supported county on your profile to unlock this leaderboard."
        }
        if let province = activeTab.province {
            return "No \(province.rawValue) matches attended yet."
        }
        if let tier = activeTab.tier {
            return "No \(tier.label) achievements unlocked yet."
        }
        return "No activity yet. Be the first to check in!"
    }

    // MARK: - Data loading

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let profilesTask: [UserProfile]        = Supa.client.from("user_profiles").select().execute().value
            async let attendanceTask: [AttendanceRecord] = Supa.client.from("user_match_attendance").select("user_id, match_id").execute().value
            async let visitsTask: [VisitGroundRef]       = Supa.client.from("user_visits").select("user_id, ground_id").execute().value
            async let matchTeamsTask: [MatchTeamRef]     = Supa.client.from("matches").select("id, home_county_team_id, away_county_team_id, ground_id").execute().value
            async let countyTeamsTask: [CountyTeamRef]   = Supa.client.from("county_teams").select("id, county_id, sport_code").execute().value
            async let countiesTask: [CountyProvinceRef]  = Supa.client.from("counties").select("id, name, province").execute().value
            async let groundsTask: [GroundCountyRef]     = Supa.client.from("grounds").select("id, county_id").execute().value
            async let userAchievementsTask: [UserAchievementRef] = Supa.client.from("user_achievements").select("user_id, achievement_id").execute().value
            async let achievementDefsTask: [AchievementDefinition] = Supa.client.from("achievement_definitions").select().execute().value

            let (profiles, attendance, visits, matchTeams, countyTeams, counties) =
                try await (profilesTask, attendanceTask, visitsTask, matchTeamsTask, countyTeamsTask, countiesTask)
            let (grounds, userAchievements, achievementDefs) =
                try await (groundsTask, userAchievementsTask, achievementDefsTask)

            let teamSportById = Dictionary(uniqueKeysWithValues: countyTeams.map { ($0.id, $0.sportCode) })
            var matchSport: [UUID: SportCode] = [:]
            for m in matchTeams {
                if let hid = m.homeCountyTeamId, let s = teamSportById[hid] { matchSport[m.id] = s }
                else if let aid = m.awayCountyTeamId, let s = teamSportById[aid] { matchSport[m.id] = s }
            }

            raw = RawData(
                profiles: profiles,
                attendance: attendance,
                visits: visits,
                matchTeams: matchTeams,
                countyTeams: countyTeams,
                counties: counties,
                grounds: grounds,
                userAchievements: userAchievements,
                achievementDefs: achievementDefs,
                matchSport: matchSport
            )

            let countyNames = Dictionary(uniqueKeysWithValues: counties.map { ($0.id, $0.name) })
            let currentProfile = profiles.first { $0.id == auth.userId }
            supportedCountyId = currentProfile?.supportedCountyId
            supportedCountyName = currentProfile?.supportedCountyId.flatMap { countyNames[$0] }

            if let uid = auth.userId {
                let friends = try await FriendService.fetchFriends(userId: uid)
                friendIds = Set(friends.map(\.id))
            } else {
                friendIds = []
            }
        } catch {
            print("Leaderboard load failed: \(error)")
        }
    }
}

// MARK: - Models

private struct LeaderboardEntry: Identifiable {
    let id: UUID
    let displayName: String
    let matchCount: Int
    let groundCount: Int
    let provinceMatchCounts: [Province: Int]
    let tierCounts: [AchievementTier: Int]
    let supportedCountyId: UUID?
    // Matches attended (home or away, either sport unless a sport filter is
    // applied) involving this entry's OWN supported county specifically --
    // distinct from matchCount, which is every match they've ever attended
    // regardless of county.
    let supportedCountyMatchCount: Int
}

private struct AttendanceRecord: Decodable {
    let userId: UUID
    let matchId: UUID
}

private struct VisitGroundRef: Decodable {
    let userId: UUID
    let groundId: UUID
}

private struct MatchTeamRef: Decodable {
    let id: UUID
    let homeCountyTeamId: UUID?
    let awayCountyTeamId: UUID?
    let groundId: UUID?
}

private struct CountyTeamRef: Decodable {
    let id: UUID
    let countyId: UUID
    let sportCode: SportCode
}

private struct GroundCountyRef: Decodable {
    let id: UUID
    let countyId: UUID
}

private struct UserAchievementRef: Decodable {
    let userId: UUID
    let achievementId: UUID
}

private struct CountyProvinceRef: Decodable {
    let id: UUID
    let name: String
    let province: Province
}

// MARK: - Row

private struct LeaderboardRow: View {
    let rank: Int
    let entry: LeaderboardEntry
    let tab: LeaderboardView.Tab
    let sortBy: LeaderboardView.SortKey
    let isCurrentUser: Bool

    private var rankLabel: String {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return "\(rank)"
        }
    }

    private var primaryCount: Int {
        if let tier = tab.tier { return entry.tierCounts[tier, default: 0] }
        if let p = tab.province { return entry.provinceMatchCounts[p] ?? 0 }
        if tab == .myCounty && sortBy == .matches { return entry.supportedCountyMatchCount }
        return sortBy == .matches ? entry.matchCount : entry.groundCount
    }

    private var primaryLabel: String {
        if let tier = tab.tier { return tier.label.lowercased() }
        return tab.province != nil ? "matches" : (sortBy == .matches ? "matches" : "grounds")
    }

    private var secondaryText: String {
        if let tier = tab.tier {
            let others = AchievementTier.allCases
                .filter { $0 != .standard && $0 != tier }
                .map { "\(entry.tierCounts[$0, default: 0]) \($0.label.lowercased())" }
                .joined(separator: " · ")
            return others
        }
        if tab.province != nil {
            return "\(entry.matchCount) total · \(entry.groundCount) grounds"
        }
        if tab == .myCounty {
            return sortBy == .matches
                ? "\(entry.groundCount) grounds"
                : "\(entry.supportedCountyMatchCount) matches"
        }
        return sortBy == .matches
            ? "\(entry.groundCount) grounds"
            : "\(entry.matchCount) matches"
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(rankLabel)
                .font(rank <= 3 ? .title2 : .body.bold())
                .frame(width: 36, alignment: .center)
                .foregroundStyle(rank <= 3 ? .primary : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(secondaryText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(primaryCount)")
                    .font(.title3.bold())
                    .foregroundStyle(.brandGreenLight)
                Text(primaryLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(isCurrentUser
                    ? Color.brandGold.opacity(0.12)
                    : Color(.secondarySystemBackground))
                .overlay {
                    if isCurrentUser {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.brandGold.opacity(0.5), lineWidth: 1)
                    }
                }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Quiz row

private struct QuizLeaderboardRow: View {
    let rank: Int
    let row: TriviaLeaderboardRow
    let period: TriviaPeriod
    let isCurrentUser: Bool

    private var rankLabel: String {
        switch rank {
        case 1: return "🥇"
        case 2: return "🥈"
        case 3: return "🥉"
        default: return "\(rank)"
        }
    }

    private var detail: String {
        if period == .daily {
            return row.perfectScores > 0 ? "Perfect score" : "\(row.points) correct"
        }
        return "\(row.quizzesPlayed) \(row.quizzesPlayed == 1 ? "quiz" : "quizzes") · \(row.perfectScores) perfect"
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(rankLabel)
                .font(rank <= 3 ? .title2 : .body.bold())
                .frame(width: 36, alignment: .center)
                .foregroundStyle(rank <= 3 ? .primary : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(row.points)")
                    .font(.title3.bold())
                    .foregroundStyle(.brandGreenLight)
                Text("pts")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(isCurrentUser
                    ? Color.brandGold.opacity(0.12)
                    : Color(.secondarySystemBackground))
                .overlay {
                    if isCurrentUser {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.brandGold.opacity(0.5), lineWidth: 1)
                    }
                }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Quiz leagues

/// The Leagues tab (between Leaderboard and Profile), matching the website's
/// Quiz Leagues page.
struct QuizLeaguesView: View {
    @EnvironmentObject private var supportedCounty: SupportedCountyStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Create a league for your friends, club or family — or join a public one — and compete on the Daily Trivia. Private leagues are joined with a code; public leagues are open to everyone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                QuizLeaguesSection()
            }
            .padding()
        }
        .navigationTitle("Quiz Leagues")
        .countyBackground(supportedCounty.countyName)
    }
}

/// "Quiz Leagues" section (shown on the Leagues tab): FPL-style private (code /
/// invite link) and public (browsable) leagues ranked on Daily Trivia
/// points. Mirrors src/components/QuizLeagues.tsx on the website.
private struct QuizLeaguesSection: View {
    @EnvironmentObject private var auth: AuthViewModel

    @State private var leagues: [QuizLeague] = []
    @State private var selectedId: UUID?
    @State private var period: TriviaPeriod = .weekly
    @State private var table: [TriviaLeaderboardRow]?
    @State private var sheet: LeagueActionSheet.Kind?
    @State private var pending: PendingAction?
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var isBusy = false

    private enum PendingAction: Identifiable {
        case leave(QuizLeague)
        case delete(QuizLeague)
        case report(QuizLeague)

        var id: String {
            switch self {
            case .leave(let l): return "leave-\(l.id)"
            case .delete(let l): return "delete-\(l.id)"
            case .report(let l): return "report-\(l.id)"
            }
        }

        var title: String {
            switch self {
            case .leave(let l): return "Leave \u{201C}\(l.name)\u{201D}?"
            case .delete(let l): return "Delete \u{201C}\(l.name)\u{201D} for everyone? This can't be undone."
            case .report(let l): return "Report \u{201C}\(l.name)\u{201D} as offensive? The GaelGrounds team will review it."
            }
        }

        var buttonTitle: String {
            switch self {
            case .leave: return "Leave league"
            case .delete: return "Delete league"
            case .report: return "Report league"
            }
        }
    }

    private var selected: QuizLeague? {
        leagues.first { $0.id == selectedId }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("🏆 Quiz Leagues").font(.title3.bold())

            if !auth.isSignedIn {
                Text("Create a league with your friends, club or family and compete on the Daily Trivia. Sign in on the Profile tab to create or join one.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    Button("+ Create") { sheet = .create }
                    Button("Join with code") { sheet = .join }
                    Button("Browse public") { sheet = .browse }
                }
                .buttonStyle(.bordered)
                .tint(.brandGreenLight)
                .font(.caption.bold())

                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundStyle(.red)
                }
                if let notice {
                    Text(notice).font(.caption.bold()).foregroundStyle(.brandGreenLight)
                }

                if leagues.isEmpty {
                    Text("You're not in any leagues yet. Create one and share the code with your friends, or browse the public leagues.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(leagues) { league in
                                Button {
                                    selectedId = league.id
                                } label: {
                                    Text((league.isPublic ? "🌍 " : "🔒 ") + league.name)
                                        .font(.subheadline.bold())
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            league.id == selectedId ? Color.brandGreen : Color(.secondarySystemBackground),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(league.id == selectedId ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let league = selected {
                        detail(league)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .gaelCard(cornerRadius: 14)
        .task(id: auth.userId) { await loadLeagues() }
        .task(id: "\(selectedId?.uuidString ?? "-")|\(period.rawValue)") { await loadTable() }
        .sheet(item: $sheet) { kind in
            LeagueActionSheet(kind: kind) { leagueId, message in
                sheet = nil
                notice = message
                Task { await loadLeagues(select: leagueId) }
            }
        }
        .confirmationDialog(
            pending?.title ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { action in
            Button(action.buttonTitle, role: .destructive) {
                Task { await perform(action) }
            }
        }
    }

    @ViewBuilder
    private func detail(_ league: QuizLeague) -> some View {
        HStack(alignment: .center) {
            Text("\(league.isPublic ? "Public" : "Private") · \(league.memberCount) \(league.memberCount == 1 ? "member" : "members") · Code \(league.joinCode)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            ShareLink(
                item: league.inviteURL,
                message: Text("Join my GaelGrounds quiz league \u{201C}\(league.name)\u{201D} — code \(league.joinCode)")
            ) {
                Label("Invite", systemImage: "square.and.arrow.up").font(.caption.bold())
            }
            .buttonStyle(.borderedProminent)
            .tint(.brandGreenLight)
        }

        Picker("Period", selection: $period) {
            Text("Today").tag(TriviaPeriod.daily)
            Text("This week").tag(TriviaPeriod.weekly)
            Text("All time").tag(TriviaPeriod.allTime)
        }
        .pickerStyle(.segmented)

        if let table {
            VStack(spacing: 8) {
                ForEach(Array(table.enumerated()), id: \.element.id) { index, row in
                    QuizLeaderboardRow(
                        rank: index + 1,
                        row: row,
                        period: period,
                        isCurrentUser: row.userId == auth.userId
                    )
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }

        HStack(spacing: 16) {
            Spacer()
            if league.isOwner {
                Button(league.isPublic ? "Make private" : "Make public") {
                    Task { await togglePublic(league) }
                }
            }
            Button("Leave league") { pending = .leave(league) }
            if league.isOwner {
                Button("Delete league", role: .destructive) { pending = .delete(league) }
            } else {
                Button("Report league") { pending = .report(league) }
            }
        }
        .font(.caption.bold())
        .disabled(isBusy)
    }

    private func loadLeagues(select: UUID? = nil) async {
        guard auth.isSignedIn else {
            leagues = []
            selectedId = nil
            return
        }
        do {
            let mine = try await QuizLeagueService.myLeagues()
            leagues = mine
            if let select {
                selectedId = select
            } else if let current = selectedId, mine.contains(where: { $0.id == current }) {
                // keep the current selection
            } else {
                selectedId = mine.first?.id
            }
        } catch is CancellationError {
            return
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't load your leagues.")
        }
    }

    private func loadTable() async {
        guard let leagueId = selectedId else {
            table = nil
            return
        }
        table = nil
        do {
            table = try await QuizLeagueService.table(leagueId: leagueId, period: period)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't load the league table.")
        }
    }

    private func togglePublic(_ league: QuizLeague) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await QuizLeagueService.setPublic(leagueId: league.id, isPublic: !league.isPublic)
            await loadLeagues(select: league.id)
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't update the league.")
        }
    }

    private func perform(_ action: PendingAction) async {
        isBusy = true
        errorMessage = nil
        notice = nil
        defer { isBusy = false }
        do {
            switch action {
            case .leave(let league):
                try await QuizLeagueService.leave(leagueId: league.id)
                selectedId = nil
                await loadLeagues()
            case .delete(let league):
                try await QuizLeagueService.delete(leagueId: league.id)
                selectedId = nil
                await loadLeagues()
            case .report(let league):
                try await QuizLeagueService.report(leagueId: league.id)
                notice = "Thanks — the GaelGrounds team will review this league."
            }
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Something went wrong. Please try again.")
        }
    }
}

/// Create / join-with-code / browse-public sheet for quiz leagues.
private struct LeagueActionSheet: View {
    enum Kind: String, Identifiable {
        case create, join, browse
        var id: String { rawValue }
    }

    let kind: Kind
    /// Called with the league to select and an optional message to show.
    let onFinished: (UUID, String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var isPublic = false
    @State private var code = ""
    @State private var search = ""
    @State private var results: [PublicQuizLeague]?
    @State private var reportedIds: Set<UUID> = []
    @State private var isBusy = false
    @State private var errorMessage: String?

    private static let consent = "Joining a league shows your display name and Daily Trivia scores to that league's members."

    private var title: String {
        switch kind {
        case .create: return "Create a league"
        case .join: return "Join a league"
        case .browse: return "Public leagues"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                content
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task(id: search) {
            guard kind == .browse else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            await runBrowse()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .create:
            Section {
                TextField("League name, e.g. Ardee Lads", text: $name)
                Picker("Visibility", selection: $isPublic) {
                    Text("🔒 Private").tag(false)
                    Text("🌍 Public").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text((isPublic
                      ? "Public leagues are listed for anyone to find and join. You can still invite people with the code. "
                      : "Private leagues can only be joined with the code or invite link. ") + Self.consent)
            }
            Section {
                Button {
                    Task { await createLeague() }
                } label: {
                    Text("Create league").frame(maxWidth: .infinity)
                }
                .disabled(isBusy || name.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
            }
        case .join:
            Section {
                TextField("6-character code", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.title3.monospaced().bold())
            } footer: {
                Text(Self.consent)
            }
            Section {
                Button {
                    Task { await joinWithCode() }
                } label: {
                    Text("Join league").frame(maxWidth: .infinity)
                }
                .disabled(isBusy || code.trimmingCharacters(in: .whitespacesAndNewlines).count != 6)
            }
        case .browse:
            Section {
                TextField("Search public leagues", text: $search)
            } footer: {
                Text(Self.consent)
            }
            Section {
                if let results {
                    if results.isEmpty {
                        Text(search.isEmpty ? "No public leagues yet — create the first!" : "No public leagues match that search.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(results) { league in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(league.name).font(.subheadline.bold())
                                    Text("\(league.memberCount) \(league.memberCount == 1 ? "member" : "members")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if reportedIds.contains(league.id) {
                                    Text("Reported").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Button("Report") { Task { await report(league) } }
                                        .font(.caption)
                                        .buttonStyle(.borderless)
                                }
                                if league.isMember {
                                    Button("View") { onFinished(league.id, nil) }
                                        .buttonStyle(.borderless)
                                } else {
                                    Button("Join") { Task { await joinPublic(league) } }
                                        .buttonStyle(.borderless)
                                        .disabled(isBusy)
                                }
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
        }
    }

    private func createLeague() async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let league = try await QuizLeagueService.create(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                isPublic: isPublic
            )
            onFinished(league.id, "League created! Share code \(league.joinCode) to invite people.")
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't create the league. Please try again.")
        }
    }

    private func joinWithCode() async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let league = try await QuizLeagueService.join(code: code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
            onFinished(league.id, nil)
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't join that league. Please try again.")
        }
    }

    private func joinPublic(_ league: PublicQuizLeague) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let joined = try await QuizLeagueService.joinPublic(leagueId: league.id)
            onFinished(joined.id, nil)
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't join that league. Please try again.")
        }
    }

    private func report(_ league: PublicQuizLeague) async {
        do {
            try await QuizLeagueService.report(leagueId: league.id)
            reportedIds.insert(league.id)
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't send the report.")
        }
    }

    private func runBrowse() async {
        do {
            results = try await QuizLeagueService.browse(search: search.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch is CancellationError {
            return
        } catch {
            errorMessage = QuizLeagueService.message(error, fallback: "Couldn't load public leagues.")
        }
    }
}
