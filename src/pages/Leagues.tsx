import QuizLeagues from '../components/QuizLeagues'

/** Quiz Leagues tab: FPL-style private/public leagues on Daily Trivia points. */
export default function Leagues() {
  return (
    <div className="page">
      <div className="page-header">
        <h1>Quiz Leagues</h1>
      </div>
      <p className="muted small leaderboard-note">
        Create a league for your friends, club or family — or join a public one — and compete on the Daily Trivia.
        Private leagues are joined with a code; public leagues are open to everyone.
      </p>
      <QuizLeagues />
    </div>
  )
}
