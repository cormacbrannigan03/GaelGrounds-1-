import { useCallback, useEffect, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { useAuth } from '../context/AuthContext'
import type { TriviaLeaderboardRow, TriviaPeriod } from '../lib/trivia'
import {
  LEAGUE_JOIN_URL,
  browsePublicLeagues,
  createLeague,
  deleteLeague,
  fetchLeagueTable,
  fetchMyLeagues,
  joinLeagueByCode,
  joinPublicLeague,
  leaveLeague,
  reportLeague,
  setLeaguePublic,
  type PublicQuizLeague,
  type QuizLeague,
} from '../lib/quizLeagues'

type Panel = 'none' | 'create' | 'join' | 'browse'

const PERIODS: { key: TriviaPeriod; label: string }[] = [
  { key: 'daily', label: 'Today' },
  { key: 'weekly', label: 'This week' },
  { key: 'all_time', label: 'All time' },
]

const CONSENT =
  "Joining a league shows your display name and Daily Trivia scores to that league's members."

const rankLabel = (rank: number) => (rank === 1 ? '🥇' : rank === 2 ? '🥈' : rank === 3 ? '🥉' : `${rank}`)

/**
 * "Quiz Leagues" at the top of the Leaderboard page: FPL-style private
 * (code/link) and public (browsable) leagues ranked on Daily Trivia points.
 * Mirrors QuizLeaguesSection in LeaderboardView.swift.
 */
export default function QuizLeagues() {
  const { user } = useAuth()
  const [searchParams, setSearchParams] = useSearchParams()
  const [leagues, setLeagues] = useState<QuizLeague[]>([])
  const [selectedId, setSelectedId] = useState<string | null>(null)
  const [period, setPeriod] = useState<TriviaPeriod>('weekly')
  const [table, setTable] = useState<TriviaLeaderboardRow[] | null>(null)
  const [panel, setPanel] = useState<Panel>('none')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<string | null>(null)

  const [newName, setNewName] = useState('')
  const [newPublic, setNewPublic] = useState(false)
  const [code, setCode] = useState('')
  const [search, setSearch] = useState('')
  const [publicLeagues, setPublicLeagues] = useState<PublicQuizLeague[] | null>(null)

  const selected = leagues.find((l) => l.id === selectedId) ?? null

  const loadLeagues = useCallback(
    async (selectId?: string) => {
      if (!user) return
      try {
        const mine = await fetchMyLeagues()
        setLeagues(mine)
        setSelectedId((prev) => selectId ?? (prev && mine.some((l) => l.id === prev) ? prev : mine[0]?.id ?? null))
      } catch (e) {
        setError((e as Error).message)
      }
    },
    [user],
  )

  useEffect(() => {
    if (!user) {
      setLeagues([])
      setSelectedId(null)
      return
    }
    loadLeagues()
  }, [user, loadLeagues])

  // Invite links: /leaderboard?join=ABC234 opens the join form pre-filled.
  useEffect(() => {
    const joinCode = searchParams.get('join')
    if (joinCode) {
      setCode(joinCode.toUpperCase().slice(0, 6))
      setPanel('join')
    }
  }, [searchParams])

  useEffect(() => {
    if (!selectedId) {
      setTable(null)
      return
    }
    let cancelled = false
    setTable(null)
    fetchLeagueTable(selectedId, period)
      .then((rows) => !cancelled && setTable(rows))
      .catch((e) => !cancelled && setError((e as Error).message))
    return () => {
      cancelled = true
    }
  }, [selectedId, period])

  useEffect(() => {
    if (panel !== 'browse' || !user) return
    let cancelled = false
    const id = window.setTimeout(() => {
      browsePublicLeagues(search.trim())
        .then((rows) => !cancelled && setPublicLeagues(rows))
        .catch((e) => !cancelled && setError((e as Error).message))
    }, 250)
    return () => {
      cancelled = true
      window.clearTimeout(id)
    }
  }, [panel, search, user])

  async function run(action: () => Promise<void>) {
    setBusy(true)
    setError(null)
    setNotice(null)
    try {
      await action()
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const onCreate = () =>
    run(async () => {
      const league = await createLeague(newName.trim(), newPublic)
      setNewName('')
      setNewPublic(false)
      setPanel('none')
      await loadLeagues(league.id)
      setNotice(`League created! Share code ${league.join_code} to invite people.`)
    })

  const onJoinCode = () =>
    run(async () => {
      const league = await joinLeagueByCode(code.trim())
      setCode('')
      setPanel('none')
      if (searchParams.get('join')) {
        searchParams.delete('join')
        setSearchParams(searchParams, { replace: true })
      }
      await loadLeagues(league.id)
    })

  const onJoinPublic = (id: string) =>
    run(async () => {
      await joinPublicLeague(id)
      setPanel('none')
      await loadLeagues(id)
    })

  async function shareInvite(league: QuizLeague) {
    const url = LEAGUE_JOIN_URL + league.join_code
    const text = `Join my GaelGrounds quiz league "${league.name}" — code ${league.join_code}`
    try {
      if (navigator.share) {
        await navigator.share({ text, url })
        return
      }
    } catch (e) {
      if (e instanceof DOMException && e.name === 'AbortError') return
    }
    try {
      await navigator.clipboard.writeText(`${text}\n${url}`)
      setNotice('Invite link copied — paste it anywhere!')
    } catch {
      setNotice(`Invite code: ${league.join_code}`)
    }
  }

  const togglePanel = (p: Panel) => {
    setError(null)
    setNotice(null)
    setPanel((current) => (current === p ? 'none' : p))
  }

  return (
    <section className="card quiz-leagues">
      <div className="quiz-leagues-header">
        <h2>🏆 Quiz Leagues</h2>
        {user && (
          <div className="quiz-leagues-actions">
            <button className={`btn btn-sm ${panel === 'create' ? 'btn-primary' : 'btn-outline'}`} onClick={() => togglePanel('create')}>
              + Create
            </button>
            <button className={`btn btn-sm ${panel === 'join' ? 'btn-primary' : 'btn-outline'}`} onClick={() => togglePanel('join')}>
              Join with code
            </button>
            <button className={`btn btn-sm ${panel === 'browse' ? 'btn-primary' : 'btn-outline'}`} onClick={() => togglePanel('browse')}>
              Browse public
            </button>
          </div>
        )}
      </div>

      {!user ? (
        <p className="muted">
          Create a league with your friends, club or family and compete on the Daily Trivia.{' '}
          <Link to="/auth">Sign in</Link> to create or join one.
        </p>
      ) : (
        <>
          {panel === 'create' && (
            <div className="quiz-league-panel">
              <input
                value={newName}
                maxLength={40}
                placeholder="League name, e.g. Ardee Lads"
                onChange={(e) => setNewName(e.target.value)}
              />
              <div className="segmented">
                <button className={!newPublic ? 'active' : ''} onClick={() => setNewPublic(false)}>
                  🔒 Private
                </button>
                <button className={newPublic ? 'active' : ''} onClick={() => setNewPublic(true)}>
                  🌍 Public
                </button>
              </div>
              <p className="muted small">
                {newPublic
                  ? 'Public leagues are listed for anyone to find and join. You can still invite people with the code.'
                  : 'Private leagues can only be joined with the code or invite link.'}{' '}
                {CONSENT}
              </p>
              <button className="btn btn-primary" disabled={busy || newName.trim().length < 3} onClick={onCreate}>
                Create league
              </button>
            </div>
          )}

          {panel === 'join' && (
            <div className="quiz-league-panel">
              <input
                value={code}
                maxLength={6}
                placeholder="6-character code"
                className="quiz-league-code-input"
                onChange={(e) => setCode(e.target.value.toUpperCase())}
              />
              <p className="muted small">{CONSENT}</p>
              <button className="btn btn-primary" disabled={busy || code.trim().length !== 6} onClick={onJoinCode}>
                Join league
              </button>
            </div>
          )}

          {panel === 'browse' && (
            <div className="quiz-league-panel">
              <input value={search} placeholder="Search public leagues" onChange={(e) => setSearch(e.target.value)} />
              <p className="muted small">{CONSENT}</p>
              {publicLeagues === null ? (
                <p className="muted">Loading…</p>
              ) : publicLeagues.length === 0 ? (
                <p className="muted">No public leagues {search.trim() ? 'match that search' : 'yet — create the first!'}</p>
              ) : (
                <ul className="quiz-league-browse">
                  {publicLeagues.map((l) => (
                    <li key={l.id}>
                      <span>
                        <strong>{l.name}</strong>
                        <span className="muted small"> · {l.member_count} {l.member_count === 1 ? 'member' : 'members'}</span>
                      </span>
                      <span className="quiz-league-browse-actions">
                        <button
                          className="link-button"
                          disabled={busy}
                          onClick={() => {
                            if (!window.confirm(`Report "${l.name}" as offensive? The GaelGrounds team will review it.`)) return
                            run(async () => {
                              await reportLeague(l.id)
                              setNotice('Thanks — the GaelGrounds team will review this league.')
                            })
                          }}
                        >
                          Report
                        </button>
                        {l.is_member ? (
                          <button
                            className="btn btn-sm btn-outline"
                            onClick={() => {
                              setSelectedId(l.id)
                              setPanel('none')
                            }}
                          >
                            View
                          </button>
                        ) : (
                          <button className="btn btn-sm btn-primary" disabled={busy} onClick={() => onJoinPublic(l.id)}>
                            Join
                          </button>
                        )}
                      </span>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          )}

          {error && <p className="error-text small">{error}</p>}
          {notice && <p className="small quiz-league-notice">{notice}</p>}

          {leagues.length === 0 ? (
            panel === 'none' && (
              <p className="muted">
                You're not in any leagues yet. Create one and share the code with your friends, or browse the public
                leagues.
              </p>
            )
          ) : (
            <>
              <div className="filter-tabs quiz-league-tabs">
                {leagues.map((l) => (
                  <button key={l.id} className={l.id === selectedId ? 'active' : ''} onClick={() => setSelectedId(l.id)}>
                    {l.is_public ? '🌍' : '🔒'} {l.name}
                  </button>
                ))}
              </div>

              {selected && (
                <div className="quiz-league-detail">
                  <div className="quiz-league-meta">
                    <span className="muted small">
                      {selected.is_public ? 'Public' : 'Private'} · {selected.member_count}{' '}
                      {selected.member_count === 1 ? 'member' : 'members'} · Code <strong>{selected.join_code}</strong>
                    </span>
                    <button className="btn btn-sm btn-primary" onClick={() => shareInvite(selected)}>
                      📤 Invite
                    </button>
                  </div>

                  <div className="segmented">
                    {PERIODS.map((p) => (
                      <button key={p.key} className={period === p.key ? 'active' : ''} onClick={() => setPeriod(p.key)}>
                        {p.label}
                      </button>
                    ))}
                  </div>

                  {table === null ? (
                    <p className="muted">Loading…</p>
                  ) : (
                    <ul className="leaderboard-list">
                      {table.map((row, i) => (
                        <li
                          key={row.user_id}
                          className={row.user_id === user.id ? 'leaderboard-row current-user' : 'leaderboard-row'}
                        >
                          <span className="leaderboard-rank">{rankLabel(i + 1)}</span>
                          <span className="leaderboard-name-block">
                            <span className="leaderboard-name">{row.display_name}</span>
                            <span className="muted small">
                              {row.quizzes_played} {row.quizzes_played === 1 ? 'quiz' : 'quizzes'}
                              {row.perfect_scores > 0 ? ` · ${row.perfect_scores} perfect` : ''}
                            </span>
                          </span>
                          <span className="leaderboard-count">
                            <strong>{row.points}</strong>
                            <span className="muted small">pts</span>
                          </span>
                        </li>
                      ))}
                    </ul>
                  )}

                  <div className="quiz-league-manage">
                    {selected.is_owner && (
                      <button
                        className="link-button"
                        disabled={busy}
                        onClick={() =>
                          run(async () => {
                            await setLeaguePublic(selected.id, !selected.is_public)
                            await loadLeagues(selected.id)
                          })
                        }
                      >
                        Make {selected.is_public ? 'private' : 'public'}
                      </button>
                    )}
                    <button
                      className="link-button"
                      disabled={busy}
                      onClick={() => {
                        if (!window.confirm(`Leave "${selected.name}"?`)) return
                        run(async () => {
                          await leaveLeague(selected.id)
                          await loadLeagues()
                        })
                      }}
                    >
                      Leave league
                    </button>
                    {selected.is_owner ? (
                      <button
                        className="link-button danger"
                        disabled={busy}
                        onClick={() => {
                          if (!window.confirm(`Delete "${selected.name}" for everyone? This can't be undone.`)) return
                          run(async () => {
                            await deleteLeague(selected.id)
                            await loadLeagues()
                          })
                        }}
                      >
                        Delete league
                      </button>
                    ) : (
                      <button
                        className="link-button"
                        disabled={busy}
                        onClick={() => {
                          if (!window.confirm(`Report "${selected.name}" as offensive? The GaelGrounds team will review it.`)) return
                          run(async () => {
                            await reportLeague(selected.id)
                            setNotice('Thanks — the GaelGrounds team will review this league.')
                          })
                        }}
                      >
                        Report league
                      </button>
                    )}
                  </div>
                </div>
              )}
            </>
          )}
        </>
      )}
    </section>
  )
}
