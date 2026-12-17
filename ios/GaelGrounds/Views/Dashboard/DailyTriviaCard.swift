import Combine
import SwiftUI

/// Home-tab Daily Trivia section: 5 GAA questions a day, playable once.
/// Matches src/components/DailyTrivia.tsx on the website.
struct DailyTriviaCard: View {
    @EnvironmentObject private var auth: AuthViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var quiz: DailyTrivia?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var started = false
    @State private var answers: [Int] = []
    @State private var isSubmitting = false
    @State private var countdown = TriviaService.secondsUntilNextQuiz()
    /// True only right after finishing in this visit -- drives the
    /// confetti, which shouldn't replay every time Home is reopened.
    @State private var justFinished = false
    /// Irish date the user finished on in this visit, so a result submitted
    /// just after midnight stays on screen until the following midnight.
    @State private var finishedOnDay: String?
    /// Whether the user is in any quiz league -- nil until known, so the
    /// "create or join a league" prompt never flashes up for members.
    @State private var inLeague: Bool?

    private let ticker = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Daily Trivia").font(.title3.bold())
                Spacer()
                Text("🧠 8 questions · once a day")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.brandGold.opacity(0.18), in: Capsule())
            }

            content
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(
                    LinearGradient(
                        colors: [Color.brandGold.opacity(0.14), Color.brandGold.opacity(0)],
                        startPoint: .topLeading,
                        endPoint: .center
                    )
                )
        }
        .gaelCard(cornerRadius: 16)
        .overlay {
            RoundedRectangle(cornerRadius: 16).stroke(Color.brandGold.opacity(0.4), lineWidth: 1)
        }
        .overlay {
            if justFinished && !reduceMotion {
                ConfettiOverlayView(colors: [.brandGold, .brandGreenLight])
                    .allowsHitTesting(false)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
        .task(id: auth.userId) { await load() }
        .task(id: leagueCheckKey) { await checkLeagues() }
        .onReceive(NotificationCenter.default.publisher(for: .quizLeagueMembershipChanged)) { _ in
            Task { await checkLeagues() }
        }
        .onReceive(ticker) { _ in
            countdown = TriviaService.secondsUntilNextQuiz()
            Task { await reloadIfNewDay() }
        }
        // The Home tab stays alive while the app is backgrounded, so check
        // for a new day's quiz whenever the app comes back to the front.
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            countdown = TriviaService.secondsUntilNextQuiz()
            Task { await reloadIfNewDay() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !auth.isSignedIn {
            Text("Test your GAA knowledge with eight new questions every day and climb the quiz leaderboard. Sign in on the Profile tab to play.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else if isLoading {
            ProgressView().frame(maxWidth: .infinity)
        } else if let quiz, !quiz.questions.isEmpty {
            if let attempt = quiz.attempt {
                resultView(quiz: quiz, attempt: attempt)
            } else if !started {
                Text("Eight GAA questions — football, hurling, history, legends and grounds. One go per day, so make it count. Points count towards the daily, weekly and all-time quiz leaderboards.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Label("By playing, your display name and score will appear on the quiz leaderboards for other GaelGrounds users. You can hide yourself any time in your Profile.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.brandGreenLight.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                Button {
                    started = true
                } label: {
                    Text("Start today's quiz").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.brandGreenLight)
            } else {
                questionView(quiz: quiz)
            }
        } else {
            Text(errorMessage ?? "Today's quiz isn't available right now.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("Try again") { Task { await load() } }
                .buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private func questionView(quiz: DailyTrivia) -> some View {
        let index = min(answers.count, quiz.questions.count - 1)
        let question = quiz.questions[index]

        HStack(spacing: 5) {
            ForEach(0..<quiz.questions.count, id: \.self) { i in
                Capsule()
                    .fill(i < answers.count ? Color.brandGreenLight : (i == index ? Color.brandGold : Color.secondary.opacity(0.2)))
                    .frame(height: 6)
            }
        }

        Text("Question \(index + 1) of \(quiz.questions.count) · \(question.categoryLabel)")
            .font(.caption)
            .foregroundStyle(.secondary)

        Text(question.question)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)

        VStack(spacing: 8) {
            ForEach(Array(question.options.enumerated()), id: \.offset) { i, option in
                Button {
                    Task { await choose(i) }
                } label: {
                    HStack(spacing: 10) {
                        Text(["A", "B", "C", "D"][i])
                            .font(.caption.bold())
                            .frame(width: 26, height: 26)
                            .background(Color.brandGreenLight.opacity(0.12), in: Circle())
                            .foregroundStyle(.brandGreenLight)
                        Text(option)
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.leading)
                        Spacer()
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)
            }
        }

        if isSubmitting {
            Text("Checking your answers…").font(.caption).foregroundStyle(.secondary)
        }
        if let errorMessage {
            Text(errorMessage).font(.caption).foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func resultView(quiz: DailyTrivia, attempt: TriviaAttempt) -> some View {
        let results = quiz.questions.enumerated().map { i, q in
            i < attempt.answers.count && attempt.answers[i] == q.correctIndex
        }
        let shareText = TriviaService.shareText(
            quizDate: quiz.quizDate,
            results: results,
            score: attempt.score,
            total: attempt.total
        )

        HStack(spacing: 12) {
            Text("🎉").font(.system(size: 30))
            VStack(alignment: .leading, spacing: 2) {
                Text("Congratulations!").font(.headline)
                Text("You've completed today's Daily Trivia.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.brandGreenLight.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).stroke(Color.brandGreenLight.opacity(0.25), lineWidth: 1)
        }

        HStack(spacing: 14) {
            Text("\(attempt.score)/\(attempt.total)")
                .font(.system(size: 38, weight: .heavy))
                .foregroundStyle(.brandGreenLight)
            VStack(alignment: .leading, spacing: 2) {
                Text(scoreMessage(attempt.score, attempt.total)).font(.headline)
                Text("Next quiz in \(TriviaService.countdownText(countdown))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        HStack(spacing: 12) {
            Text(results.map { $0 ? "🟩" : "🟥" }.joined())
                .font(.title3)
                .accessibilityLabel("\(attempt.score) out of \(attempt.total) correct")
            Spacer(minLength: 0)
            ShareLink(item: shareText) {
                Label("Share your score", systemImage: "square.and.arrow.up")
                    .font(.subheadline.bold())
            }
            .buttonStyle(.borderedProminent)
            .tint(.brandGreenLight)
        }

        if inLeague == false {
            Button {
                NotificationCenter.default.post(name: .openQuizLeaguesTab, object: nil)
            } label: {
                HStack(spacing: 12) {
                    Text("🏆").font(.system(size: 26))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Play against your mates").font(.subheadline.bold())
                        Text("Create or join a Quiz League and see who tops the table each week →")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color.brandGold.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).stroke(Color.brandGold.opacity(0.5), lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }

        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(quiz.questions.enumerated()), id: \.element.id) { i, q in
                let given = i < attempt.answers.count ? attempt.answers[i] : -1
                let correct = q.correctIndex ?? 0
                let isRight = given == correct
                VStack(alignment: .leading, spacing: 2) {
                    Text(q.question).font(.subheadline.weight(.semibold))
                    if isRight {
                        Text("✅ \(q.options[correct])").font(.caption)
                    } else {
                        HStack(spacing: 4) {
                            Text("❌")
                            if q.options.indices.contains(given) {
                                Text(q.options[given]).strikethrough().foregroundStyle(.secondary)
                                Text("→")
                            }
                            Text(q.options[correct]).bold()
                        }
                        .font(.caption)
                    }
                }
            }
        }

        Text("See the quiz leaders on the Leaderboard tab.")
            .font(.caption)
            .foregroundStyle(.secondary)

        if inLeague == true {
            Button {
                NotificationCenter.default.post(name: .openQuizLeaguesTab, object: nil)
            } label: {
                Text("Check your league table →")
                    .font(.caption.bold())
                    .foregroundStyle(.brandGreenLight)
            }
            .buttonStyle(.plain)
        }

        NavigationLink(value: LogPastGamesRoute()) {
            Text("Been to a game this year? Log it →")
                .font(.caption.bold())
                .foregroundStyle(.brandGreenLight)
        }
    }

    /// Changes when the user signs in/out or finishes today's quiz, which is
    /// when league membership needs (re)checking for the result screen.
    private var leagueCheckKey: String {
        "\(auth.userId?.uuidString ?? "")|\(quiz?.attempt != nil)"
    }

    private func checkLeagues() async {
        guard auth.isSignedIn, quiz?.attempt != nil else { return }
        // On failure leave it unknown: better no prompt than a wrong one.
        if let leagues = try? await QuizLeagueService.myLeagues() {
            inLeague = !leagues.isEmpty
        }
    }

    private func scoreMessage(_ score: Int, _ total: Int) -> String {
        if score == total { return "Perfect score! 🏆" }
        if score >= total - 1 { return "Savage effort!" }
        if score >= (total + 1) / 2 { return "Not bad at all." }
        return "Tough one today."
    }

    /// A new quiz unlocks at midnight Irish time. Never swaps the questions
    /// out from under someone mid-quiz (the server still accepts yesterday's
    /// answers as a grace period).
    private func reloadIfNewDay() async {
        guard auth.isSignedIn, let quiz, !isLoading, !isSubmitting else { return }
        let today = TriviaService.irishToday()
        guard quiz.quizDate != today, finishedOnDay != today else { return }
        let midQuiz = started && quiz.attempt == nil
        guard !midQuiz else { return }
        await load()
    }

    private func load() async {
        justFinished = false
        started = false
        answers = []
        errorMessage = nil
        guard auth.isSignedIn else {
            quiz = nil
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            quiz = try await TriviaService.fetchToday()
        } catch {
            print("Daily trivia load failed: \(error)")
            errorMessage = "Couldn't load today's quiz. Please try again."
        }
    }

    private func choose(_ option: Int) async {
        guard let current = quiz, !isSubmitting else { return }
        answers.append(option)
        guard answers.count == current.questions.count else { return }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            let result = try await TriviaService.submit(quizDate: current.quizDate, answers: answers)
            var updated = current
            for i in updated.questions.indices where i < result.correct.count {
                updated.questions[i].correctIndex = result.correct[i]
            }
            updated.attempt = TriviaAttempt(answers: result.answers, score: result.score, total: result.total)
            quiz = updated
            justFinished = true
            finishedOnDay = TriviaService.irishToday()
        } catch is TriviaService.AlreadyPlayedError {
            await load()
        } catch {
            answers.removeLast()
            errorMessage = "Couldn't submit your answers. Check your connection and try again."
        }
    }
}
