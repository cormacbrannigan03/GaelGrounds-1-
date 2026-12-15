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
    @State private var isOptedIn = false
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

    var body: some View {
        VStack(spacing: 0) {
            // MARK: Scrollable tab bar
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
            .background(Color(.systemBackground).shadow(.drop(color: .black.opacity(0.06), radius: 2, y: 1)))

            // MARK: Content
            ScrollView {
                VStack(spacing: 14) {
                    if activeTab.quizPeriod != nil {
                        // Quiz boards are open to every account that has opted in.
                        if auth.isSignedIn && !isOptedIn {
                            Text("Turn on “Appear on leaderboards” in your Profile to get ranked on the quiz.")
                                .font(.footnote.bold())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(Color.brandGold.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                        }
                    } else if !premium.isPremium {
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
        }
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
        Text("1 point per correct answer in the Daily Trivia on the Home tab\(period == .weekly ? " · week runs Monday to Sunday" : ""). Everyone who's opted in on their Profile appears here — no Premium needed.")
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
            isOptedIn = currentProfile?.leaderboardOptIn ?? false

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
            return row.perfectScores > 0 ? "Perfect score" : "\(row.points)/5 correct"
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
