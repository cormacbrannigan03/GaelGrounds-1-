import { useCallback, useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { useAuth } from '../context/AuthContext'
import ConfettiOverlay from './ConfettiOverlay'
import { todayInIreland } from '../lib/format'
import {
  TRIVIA_CATEGORY_LABELS,
  TRIVIA_SECONDS_PER_QUESTION,
  answerTrivia,
  buildShareText,
  fetchTriviaState,
  formatCountdown,
  secondsUntilNextQuiz,
  type TriviaState,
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
  const [quiz, setQuiz] = useState<TriviaState | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  // Waiting on the server (starting, or sending an answer).
  const [busy, setBusy] = useState(false)
  // When the current question's clock runs out (ms since epoch, local clock),
  // worked out from the server's seconds_left so device clock skew can't matter.
  const [deadline, setDeadline] = useState<number | null>(null)
  const [now, setNow] = useState(() => Date.now())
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
  // Question index a timeout has already been sent for, so it's sent once.
  const timedOutIndex = useRef<number | null>(null)

  const hasPlayed = quiz?.state === 'done'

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

  const applyState = useCallback((next: TriviaState) => {
    setQuiz(next)
    if (next.state === 'in_progress') {
      setDeadline(Date.now() + next.seconds_left * 1000)
      setNow(Date.now())
    } else {
      setDeadline(null)
    }
  }, [])

  const load = useCallback(async () => {
    setLoading(true)
    setError(null)
    // After a reload, a question whose clock ran out may need its timeout sent again.
    timedOutIndex.current = null
    try {
      applyState(await fetchTriviaState(false))
    } catch {
      setError("Couldn't load today's quiz. Please try again.")
    } finally {
      setLoading(false)
    }
  }, [applyState])

  useEffect(() => {
    if (!user) {
      setQuiz(null)
      setLoading(false)
      return
    }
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
    if (!user || !quiz || loading || busy || finishedOnDay === today) return
    // Don't yank a question away from someone mid-quiz at midnight -- they
    // finish the quiz they started.
    if (quiz.quiz_date !== today && quiz.state !== 'in_progress') {
      setJustFinished(false)
      load()
    }
  }, [today, quiz, user, loading, busy, finishedOnDay, load])

  const answer = useCallback(
    async (choice: number) => {
      if (!quiz || quiz.state !== 'in_progress' || busy) return
      setBusy(true)
      setError(null)
      try {
        const next = await answerTrivia(quiz.quiz_date, quiz.index, choice)
        if (next.state === 'done') {
          setJustFinished(true)
          setFinishedOnDay(todayInIreland())
        }
        applyState(next)
      } catch {
        setError("Couldn't send your answer. Check your connection and try again.")
      } finally {
        setBusy(false)
      }
    },
    [quiz, busy, applyState],
  )

  // The question clock: tick, and send a timeout when it runs out.
  const remaining = deadline === null ? 0 : Math.max(0, (deadline - now) / 1000)
  useEffect(() => {
    if (deadline === null) return
    const id = window.setInterval(() => setNow(Date.now()), 100)
    return () => window.clearInterval(id)
  }, [deadline])
  useEffect(() => {
    if (!quiz || quiz.state !== 'in_progress' || busy || error || remaining > 0) return
    if (timedOutIndex.current === quiz.index) return
    timedOutIndex.current = quiz.index
    answer(-1)
  }, [quiz, busy, error, remaining, answer])

  async function start() {
    setBusy(true)
    setError(null)
    try {
      applyState(await fetchTriviaState(true))
    } catch {
      setError("Couldn't start the quiz. Check your connection and try again.")
    } finally {
      setBusy(false)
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

  if (!quiz) {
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
  if (quiz.state === 'done') {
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
                  {right ? '✅ ' : given[i] === -1 ? '⏱ ' : '❌ '}
                  {right ? (
                    q.options[q.correct_index ?? 0]
                  ) : given[i] === -1 ? (
                    <>
                      <span className="muted">Out of time</span> → <strong>{q.options[q.correct_index ?? 0]}</strong>
                    </>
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

  if (quiz.state === 'not_started') {
    return (
      <section className="trivia-card">
        {header}
        <p className="muted">
          Eight GAA questions — football, hurling, history, legends and grounds. One go per day, so make it count. Points go
          towards the daily, weekly and all-time quiz leaderboards.
        </p>
        <p className="trivia-timer-notice">
          ⏱ <strong>{TRIVIA_SECONDS_PER_QUESTION} seconds per question</strong> — no time for Googling! The clock keeps
          running if you leave, so only start when you're ready.
        </p>
        <p className="small trivia-leaderboard-notice">
          ℹ️ By playing, your display name and score will appear on the quiz leaderboards for other GaelGrounds users.
          You can hide yourself any time in your <Link to="/profile">Profile</Link>.
        </p>
        <button className="btn btn-primary" disabled={busy} onClick={start}>
          {busy ? 'Starting…' : "Start today's quiz"}
        </button>
        {error && <p className="error-text small">{error}</p>}
      </section>
    )
  }

  const q = quiz.question
  const secondsShown = Math.ceil(remaining)
  return (
    <section className="trivia-card">
      {header}
      <div className="trivia-progress" aria-hidden="true">
        {Array.from({ length: quiz.total }, (_, i) => (
          <span key={i} className={i < quiz.index ? 'done' : i === quiz.index ? 'current' : ''} />
        ))}
      </div>
      <div className="trivia-question-meta">
        <p className="muted small">
          Question {quiz.index + 1} of {quiz.total} · {TRIVIA_CATEGORY_LABELS[q.category] ?? q.category}
        </p>
        <span className={`trivia-timer-count${secondsShown <= 5 ? ' low' : ''}`} role="timer" aria-live="off">
          ⏱ {secondsShown}s
        </span>
      </div>
      <div className={`trivia-timer${secondsShown <= 5 ? ' low' : ''}`} aria-hidden="true">
        <span style={{ width: `${(remaining / TRIVIA_SECONDS_PER_QUESTION) * 100}%` }} />
      </div>
      <h3 className="trivia-question">{q.question}</h3>
      <div className="trivia-options">
        {q.options.map((option, i) => (
          <button key={i} className="trivia-option" disabled={busy || remaining <= 0} onClick={() => answer(i)}>
            <span className="trivia-option-letter">{'ABCD'[i]}</span>
            {option}
          </button>
        ))}
      </div>
      {remaining <= 0 && !error && <p className="muted small">⏱ Out of time — next question…</p>}
      {error && (
        <p className="error-text small">
          {error}{' '}
          <button className="btn btn-outline btn-sm" onClick={load}>
            Try again
          </button>
        </p>
      )}
    </section>
  )
}
