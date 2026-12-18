import { supabase } from './supabaseClient'

// Daily Trivia: 8 questions a day, the same 8 for everyone, one attempt per
// user per day (midnight Irish time), 15 seconds per question. Everything
// that matters -- which questions are today's, the correct answers, scoring,
// the clock and the once-a-day rule -- lives server-side
// (supabase/migrations/20261215120000_daily_trivia.sql and
// 20261218090000_daily_trivia_timed_questions.sql). Questions are served one
// at a time, and correct answers only come back once the quiz is finished.

export type TriviaQuestion = {
  id: string
  category: string
  question: string
  options: string[]
  /** null until the user has played today. */
  correct_index: number | null
}

export type TriviaAttempt = {
  /** Chosen option per question; -1 means the clock ran out. */
  answers: number[]
  score: number
  total: number
}

export type DailyTrivia = {
  quiz_date: string
  questions: TriviaQuestion[]
  attempt: TriviaAttempt | null
}

/** Seconds allowed per question (the server enforces it). */
export const TRIVIA_SECONDS_PER_QUESTION = 15

export type TriviaState =
  | { state: 'not_started'; quiz_date: string; total: number }
  | {
      state: 'in_progress'
      quiz_date: string
      total: number
      /** 0-based index of the question on screen. */
      index: number
      question: TriviaQuestion
      /** Time left on this question's clock when the server replied. */
      seconds_left: number
    }
  | ({ state: 'done' } & DailyTrivia & { attempt: TriviaAttempt })

/** Page load (start = false) or "Start today's quiz" (start = true). */
export async function fetchTriviaState(start = false): Promise<TriviaState> {
  const { data, error } = await supabase.rpc('daily_trivia_state', { p_start: start })
  if (error) throw error
  return data as unknown as TriviaState
}

/** Answer the current question (-1 = ran out of time); returns what's next. */
export async function answerTrivia(quizDate: string, index: number, choice: number): Promise<TriviaState> {
  const { data, error } = await supabase.rpc('daily_trivia_answer', {
    p_quiz_date: quizDate,
    p_index: index,
    p_choice: choice,
  })
  if (error) throw error
  return data as unknown as TriviaState
}

export type TriviaResult = {
  quiz_date: string
  score: number
  total: number
  answers: number[]
  correct: number[]
}

export type TriviaPeriod = 'daily' | 'weekly' | 'all_time'

export type TriviaLeaderboardRow = {
  user_id: string
  display_name: string
  points: number
  quizzes_played: number
  perfect_scores: number
}

export const TRIVIA_CATEGORY_LABELS: Record<string, string> = {
  football: 'Football',
  hurling: 'Hurling',
  history: 'History',
  rules: 'Rules',
  legends: 'Legends',
  counties: 'Counties',
  grounds: 'Grounds',
  competitions: 'Competitions',
  ladies_camogie: 'Ladies & Camogie',
}

export async function fetchDailyTrivia(): Promise<DailyTrivia> {
  const { data, error } = await supabase.rpc('get_daily_trivia')
  if (error) throw error
  return data as unknown as DailyTrivia
}

export class AlreadyPlayedError extends Error {}

export async function submitDailyTrivia(quizDate: string, answers: number[]): Promise<TriviaResult> {
  const { data, error } = await supabase.rpc('submit_daily_trivia', {
    p_quiz_date: quizDate,
    p_answers: answers,
  })
  if (error) {
    if (error.code === '23505') throw new AlreadyPlayedError(error.message)
    throw error
  }
  return data as unknown as TriviaResult
}

export async function fetchTriviaLeaderboard(period: TriviaPeriod): Promise<TriviaLeaderboardRow[]> {
  const { data, error } = await supabase.rpc('trivia_leaderboard', { p_period: period })
  if (error) throw error
  return data ?? []
}

/** Seconds until the next quiz unlocks at midnight Irish time. */
export function secondsUntilNextQuiz(now = new Date()): number {
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Europe/Dublin',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hourCycle: 'h23',
  }).formatToParts(now)
  const get = (type: string) => Number(parts.find((p) => p.type === type)?.value ?? 0)
  const elapsed = get('hour') * 3600 + get('minute') * 60 + get('second')
  return Math.max(0, 24 * 3600 - elapsed)
}

export function formatCountdown(totalSeconds: number): string {
  const h = Math.floor(totalSeconds / 3600)
  const m = Math.floor((totalSeconds % 3600) / 60)
  return h > 0 ? `${h}h ${m}m` : `${m}m`
}

export const TRIVIA_SHARE_URL = 'https://app.gaelgrounds.ie'

/**
 * Wordle-style share text: one square per question, no answers given away.
 * Kept identical to TriviaService.shareText on iOS.
 *
 *   GaelGrounds Daily Trivia · 15 Dec
 *   🟩🟥🟩🟩🟩 4/5
 *   Think you can beat me? https://app.gaelgrounds.ie
 */
export function buildShareText(quizDate: string, results: boolean[], score: number, total: number): string {
  const [y, m, d] = quizDate.split('-').map(Number)
  const dateLabel = new Date(Date.UTC(y, m - 1, d)).toLocaleDateString('en-IE', {
    day: 'numeric',
    month: 'short',
    timeZone: 'UTC',
  })
  const squares = results.map((right) => (right ? '🟩' : '🟥')).join('')
  return `GaelGrounds Daily Trivia · ${dateLabel}\n${squares} ${score}/${total}\nThink you can beat me? ${TRIVIA_SHARE_URL}`
}
