import { useCallback, useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { useAuth } from '../context/AuthContext'
import ConfettiOverlay from './ConfettiOverlay'
import { todayInIreland } from '../lib/format'
import {
  AlreadyPlayedError,
  TRIVIA_CATEGORY_LABELS,
  buildShareText,
  fetchDailyTrivia,
  formatCountdown,
  secondsUntilNextQuiz,
  submitDailyTrivia,
  type DailyTrivia as DailyTriviaData,
} from '../lib/trivia'
import { fetchMyLeagues } from '../lib/quizLeagues'

function scoreMessage(score: number, total: number) {
  if (score === total) return 'Perfect score! 🏆'
  if (score >= total - 1) return 'Savage effort!'
  if (score >= Math.ceil(total / 2)) return 'Not bad at all.'
  return 'Tough one today.'
}

export default function DailyTrivia() {
  const { user } = useAuth()
  const [quiz, setQuiz] = useState<DailyTriviaData | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [started, setStarted] = useState(false)
  const [current, setCurrent] = useState(0)
  const [answers, setAnswers] = useState<number[]>([])
  const [submitting, setSubmitting] = useState(false)
  const [countdown, setCountdown] = useState(() => secondsUntilNextQuiz())
  // True only right after finishing in this visit -- drives the confetti,
  // which shouldn't replay every time the home page is reopened.
  const [justFinished, setJustFinished] = useState(false)
  // Irish date the user finished on in this visit, so a result submitted
  // just after midnight stays on screen until the following midnight.
  const [finishedOnDay, setFinishedOnDay] = useState<string | null>(null)
  const [shareStatus, setShareStatus] = useState<'idle' | 'copied' | 'failed'>('idle')
  // Whether the user belongs to any quiz league -- null until known, so the
  // "create or join a league" prompt never flashes up for existing members.
  const [inLeague, setInLeague] = useState<boolean | null>(null)

  const hasPlayed = quiz?.attempt != null

  useEffect(() => {
    if (!user || !hasPlayed) return
    let cancelled = false
    fetchMyLeagues()
      .then((leagues) => {
        if (!cancelled) setInLeague(leagues.length > 0)
      })
      .catch(() => {
        // Leave it unknown: better no prompt than a wrong one.
      })
    return () => {
      cancelled = true
    }
  }, [user, hasPlayed])

  const load = useCallback(async () => {
    setLoading(true)
    setError(null)
    try {
      setQuiz(await fetchDailyTrivia())
    } catch {
      setError("Couldn't load today's quiz. Please try again.")
    } finally {
      setLoading(false)
    }
  }, [])

  useEffect(() => {
    if (!user) {
      setQuiz(null)
      setLoading(false)
      return
    }
    setStarted(false)
    setCurrent(0)
    setAnswers([])
    load()
  }, [user, load])

  // A new quiz unlocks at midnight Irish time. Keep "today" current while
  // the page sits open, and re-check whenever the tab comes back into view
  // (e.g. a laptop woken the next morning), so yesterday's quiz never lingers.
  const [today, setToday] = useState(() => todayInIreland())
  useEffect(() => {
    const tick = () => {
      setCountdown(secondsUntilNextQuiz())
      setToday(todayInIreland())
    }
    const id = window.setInterval(tick, 30_000)
    const onVisible = () => {
      if (document.visibilityState === 'visible') tick()
    }
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      window.clearInterval(id)
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [])

  useEffect(() => {
    if (!user || !quiz || loading || submitting || finishedOnDay === today) return
    // Don't yank the questions away from someone mid-quiz at midnight --
    // the server still accepts yesterday's answers as a grace period.
    const midQuiz = started && !quiz.attempt
    if (quiz.quiz_date !== today && !midQuiz) {
      setStarted(false)
      setCurrent(0)
      setAnswers([])
      setJustFinished(false)
      load()
    }
  }, [today, quiz, user, loading, submitting, finishedOnDay, started, load])

  async function choose(optionIndex: number) {
    if (!quiz || submitting) return
    const next = [...answers, optionIndex]
    setAnswers(next)
    if (next.length < quiz.questions.length) {
      setCurrent(next.length)
      return
    }
    setSubmitting(true)
    setError(null)
    try {
      const result = await submitDailyTrivia(quiz.quiz_date, next)
      setQuiz({
        ...quiz,
        questions: quiz.questions.map((q, i) => ({ ...q, correct_index: result.correct[i] })),
        attempt: { answers: result.answers, score: result.score, total: result.total },
      })
      setJustFinished(true)
      setFinishedOnDay(todayInIreland())
    } catch (e) {
      if (e instanceof AlreadyPlayedError) {
        await load()
      } else {
        setError("Couldn't submit your answers. Check your connection and try again.")
        setAnswers(next.slice(0, -1))
      }
    } finally {
      setSubmitting(false)
    }
  }

  const header = (
    <div className="trivia-header">
      <h2>Daily Trivia</h2>
      <span className="trivia-badge">🧠 8 questions · once a day</span>
    </div>
  )

  if (!user) {
    return (
      <section className="trivia-card">
        {header}
        <p className="muted">Test your GAA knowledge with eight new questions every day and climb the quiz leaderboard.</p>
        <Link to="/auth" className="btn btn-primary">
          Sign in to play
        </Link>
      </section>
    )
  }

  if (loading) {
    return (
      <section className="trivia-card">
        {header}
        <p className="muted">Loading today's quiz…</p>
      </section>
    )
  }

  if (!quiz || quiz.questions.length === 0) {
    return (
      <section className="trivia-card">
        {header}
        <p className="muted">{error ?? "Today's quiz isn't available right now."}</p>
        <button className="btn btn-outline btn-sm" onClick={load}>
          Try again
        </button>
      </section>
    )
  }

  // Already played today: congratulations, score, share, full review.
  if (quiz.attempt) {
    const { score, total, answers: given } = quiz.attempt
    const results = quiz.questions.map((q, i) => given[i] === q.correct_index)
    const shareText = buildShareText(quiz.quiz_date, results, score, total)
    const reduceMotion =
      typeof window !== 'undefined' && window.matchMedia?.('(prefers-reduced-motion: reduce)').matches

    async function share() {
      try {
        if (navigator.share) {
          await navigator.share({ text: shareText })
          return
        }
      } catch (e) {
        // User closed the share sheet -- not an error worth showing.
        if (e instanceof DOMException && e.name === 'AbortError') return
      }
      try {
        await navigator.clipboard.writeText(shareText)
        setShareStatus('copied')
      } catch {
        setShareStatus('failed')
      }
      window.setTimeout(() => setShareStatus('idle'), 2500)
    }

    return (
      <section className="trivia-card">
        {justFinished && !reduceMotion && <ConfettiOverlay colors={['#d9a441', '#14603f']} />}
        {header}
        <div className="trivia-congrats">
          <span className="trivia-congrats-emoji" aria-hidden="true">
            🎉
          </span>
          <span>
            <strong>Congratulations!</strong>
            <span className="muted small trivia-next">You've completed today's Daily Trivia.</span>
          </span>
        </div>
        <div className="trivia-score">
          <span className="trivia-score-value">
            {score}/{total}
          </span>
          <span>
            <strong>{scoreMessage(score, total)}</strong>
            <span className="muted small trivia-next">Next quiz in {formatCountdown(countdown)}</span>
          </span>
        </div>
        <div className="trivia-share">
          <span className="trivia-share-squares" aria-label={`${score} out of ${total} correct`}>
            {results.map((right) => (right ? '🟩' : '🟥')).join('')}
          </span>
          <button className="btn btn-primary" onClick={share}>
            📤 Share your score
          </button>
          {shareStatus === 'copied' && <span className="small trivia-share-status">Copied — paste it anywhere!</span>}
          {shareStatus === 'failed' && (
            <span className="small error-text trivia-share-status">Couldn't copy — try again.</span>
          )}
        </div>
        {inLeague === false && (
          <Link to="/leagues" className="trivia-league-prompt">
            <span className="trivia-league-prompt-icon" aria-hidden="true">
              🏆
            </span>
            <span>
              <strong>Play against your mates</strong>
              <span className="muted small trivia-next">
                Create or join a Quiz League and see who tops the table each week →
              </span>
            </span>
          </Link>
        )}
        <ol className="trivia-review">
          {quiz.questions.map((q, i) => {
            const right = given[i] === q.correct_index
            return (
              <li key={q.id} className={right ? 'correct' : 'wrong'}>
                <span className="trivia-review-question">{q.question}</span>
                <span className="small">
                  {right ? '✅ ' : '❌ '}
                  {right ? (
                    q.options[q.correct_index ?? 0]
                  ) : (
                    <>
                      <s className="muted">{q.options[given[i]]}</s> → <strong>{q.options[q.correct_index ?? 0]}</strong>
                    </>
                  )}
                </span>
              </li>
            )
          })}
        </ol>
        <div className="trivia-next-links">
          <Link to="/leaderboard?tab=quizDaily" className="link">
            See today's quiz leaders →
          </Link>
          {inLeague && (
            <Link to="/leagues" className="link">
              Check your league table →
            </Link>
          )}
          <Link to="/log-2026" className="link">
            Been to a game this year? Log it →
          </Link>
        </div>
      </section>
    )
  }

  if (!started) {
    return (
      <section className="trivia-card">
        {header}
        <p className="muted">
          Eight GAA questions — football, hurling, history, legends and grounds. One go per day, so make it count. Points go
          towards the daily, weekly and all-time quiz leaderboards.
        </p>
        <p className="small trivia-leaderboard-notice">
          ℹ️ By playing, your display name and score will appear on the quiz leaderboards for other GaelGrounds users.
          You can hide yourself any time in your <Link to="/profile">Profile</Link>.
        </p>
        <button className="btn btn-primary" onClick={() => setStarted(true)}>
          Start today's quiz
        </button>
      </section>
    )
  }

  const q = quiz.questions[current]
  return (
    <section className="trivia-card">
      {header}
      <div className="trivia-progress" aria-hidden="true">
        {quiz.questions.map((_, i) => (
          <span key={i} className={i < answers.length ? 'done' : i === current ? 'current' : ''} />
        ))}
      </div>
      <p className="muted small">
        Question {current + 1} of {quiz.questions.length} · {TRIVIA_CATEGORY_LABELS[q.category] ?? q.category}
      </p>
      <h3 className="trivia-question">{q.question}</h3>
      <div className="trivia-options">
        {q.options.map((option, i) => (
          <button key={i} className="trivia-option" disabled={submitting} onClick={() => choose(i)}>
            <span className="trivia-option-letter">{'ABCD'[i]}</span>
            {option}
          </button>
        ))}
      </div>
      {submitting && <p className="muted small">Checking your answers…</p>}
      {error && <p className="error-text small">{error}</p>}
    </section>
  )
}
