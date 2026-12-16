import { useCallback, useEffect, useMemo, useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase } from '../lib/supabaseClient'
import { useAuth } from '../context/AuthContext'
import { useAchievements } from '../hooks/useAchievements'
import { FREE_MATCH_LIMIT, fetchTotalMatchCount } from '../lib/matchLimits'
import type { AchievementDefinition } from '../lib/achievements'
import AchievementUnlockedModal from '../components/AchievementUnlockedModal'

// "Log your 2026 games": every 2026 result, filtered to the user's county by
// default, with one-tap "I was there". Gives new users something to do in
// the app before the 2027 season starts. Mirrors LogPastGamesView.swift.
const SEASON_START = '2026-01-01T00:00:00Z'

type Row = {
  id: string
  competition: string | null
  played_at: string
  home_score: string | null
  away_score: string | null
  ground_id: string | null
  home_county_team_id: string | null
  away_county_team_id: string | null
}

type Game = Row & {
  homeName: string
  awayName: string
  homeCountyId: string | null
  awayCountyId: string | null
  groundName: string | null
}

export default function LogPastGames() {
  const { user, supportedCounty } = useAuth()
  const { evaluate } = useAchievements(user?.id)
  const [games, setGames] = useState<Game[]>([])
  const [attendance, setAttendance] = useState<Map<string, string>>(new Map()) // match_id -> attendance id
  const [loading, setLoading] = useState(true)
  const [onlyMyCounty, setOnlyMyCounty] = useState(true)
  const [isPremium, setIsPremium] = useState(false)
  const [totalLogged, setTotalLogged] = useState(0)
  const [busyId, setBusyId] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [unlocked, setUnlocked] = useState<AchievementDefinition[] | null>(null)

  const refreshCounts = useCallback(async () => {
    if (!user) return
    const [{ data: profile }, count] = await Promise.all([
      supabase.from('user_profiles').select('is_premium').eq('id', user.id).single(),
      fetchTotalMatchCount(user.id),
    ])
    setIsPremium(profile?.is_premium ?? false)
    setTotalLogged(count)
  }, [user])

  useEffect(() => {
    if (!user) return
    let cancelled = false
    async function load() {
      setLoading(true)
      const { data: rows } = await supabase
        .from('matches')
        .select('id, competition, played_at, home_score, away_score, ground_id, home_county_team_id, away_county_team_id')
        .gte('played_at', SEASON_START)
        .lt('played_at', new Date().toISOString())
        .not('home_score', 'is', null)
        .not('away_score', 'is', null)
        .order('played_at', { ascending: false })
        .limit(1000)
      const matches: Row[] = (rows ?? []).filter(
        (m): m is typeof m & { played_at: string } => m.played_at !== null,
      )

      const teamIds = [...new Set(matches.flatMap((m) => [m.home_county_team_id, m.away_county_team_id]).filter(Boolean))] as string[]
      const groundIds = [...new Set(matches.map((m) => m.ground_id).filter(Boolean))] as string[]
      const [{ data: teams }, { data: grounds }, { data: mine }] = await Promise.all([
        teamIds.length ? supabase.from('county_teams').select('id, county_id').in('id', teamIds) : Promise.resolve({ data: [] as { id: string; county_id: string }[] }),
        groundIds.length ? supabase.from('grounds').select('id, name').in('id', groundIds) : Promise.resolve({ data: [] as { id: string; name: string }[] }),
        supabase.from('user_match_attendance').select('id, match_id').eq('user_id', user!.id),
      ])
      const countyIds = [...new Set((teams ?? []).map((t) => t.county_id))]
      const { data: counties } = countyIds.length
        ? await supabase.from('counties').select('id, name').in('id', countyIds)
        : { data: [] as { id: string; name: string }[] }

      const countyName = new Map((counties ?? []).map((c) => [c.id, c.name]))
      const teamCounty = new Map((teams ?? []).map((t) => [t.id, t.county_id]))
      const groundName = new Map((grounds ?? []).map((g) => [g.id, g.name]))

      const resolved: Game[] = matches.map((m) => {
        const hc = m.home_county_team_id ? teamCounty.get(m.home_county_team_id) ?? null : null
        const ac = m.away_county_team_id ? teamCounty.get(m.away_county_team_id) ?? null : null
        return {
          ...m,
          homeCountyId: hc,
          awayCountyId: ac,
          homeName: (hc && countyName.get(hc)) || 'TBC',
          awayName: (ac && countyName.get(ac)) || 'TBC',
          groundName: m.ground_id ? groundName.get(m.ground_id) ?? null : null,
        }
      })

      if (cancelled) return
      setGames(resolved)
      setAttendance(new Map((mine ?? []).map((a) => [a.match_id, a.id])))
      setLoading(false)
    }
    load()
    refreshCounts()
    return () => {
      cancelled = true
    }
  }, [user, refreshCounts])

  const shown = useMemo(() => {
    const sorted = [...games].sort((a, b) => b.played_at.localeCompare(a.played_at))
    if (!onlyMyCounty || !supportedCounty) return sorted
    return sorted.filter((g) => g.homeCountyId === supportedCounty.id || g.awayCountyId === supportedCounty.id)
  }, [games, onlyMyCounty, supportedCounty])

  const byMonth = useMemo(() => {
    const groups: { label: string; games: Game[] }[] = []
    for (const g of shown) {
      const label = new Date(g.played_at).toLocaleDateString('en-IE', { month: 'long', year: 'numeric' })
      const last = groups[groups.length - 1]
      if (last && last.label === label) last.games.push(g)
      else groups.push({ label, games: [g] })
    }
    return groups
  }, [shown])

  const loggedThisSeason = games.filter((g) => attendance.has(g.id)).length
  const freeLeft = Math.max(0, FREE_MATCH_LIMIT - totalLogged)
  const atLimit = !isPremium && freeLeft === 0

  async function logGame(game: Game) {
    if (!user) return
    setBusyId(game.id)
    setError(null)
    const { data, error: insertError } = await supabase
      .from('user_match_attendance')
      .insert({ match_id: game.id, user_id: user.id })
      .select('id')
      .single()
    if (insertError || !data) {
      setError(
        atLimit
          ? "You've used your 10 free games — upgrade to Premium to log more."
          : "Couldn't log that game — please try again.",
      )
    } else {
      setAttendance((prev) => new Map(prev).set(game.id, data.id))
      const newly = await evaluate()
      if (newly.length > 0) setUnlocked(newly)
    }
    await refreshCounts()
    setBusyId(null)
  }

  async function undoGame(game: Game) {
    const attendanceId = attendance.get(game.id)
    if (!attendanceId) return
    setBusyId(game.id)
    setError(null)
    const { error: deleteError } = await supabase.from('user_match_attendance').delete().eq('id', attendanceId)
    if (!deleteError) {
      setAttendance((prev) => {
        const next = new Map(prev)
        next.delete(game.id)
        return next
      })
      await evaluate()
    }
    await refreshCounts()
    setBusyId(null)
  }

  if (!user) {
    return (
      <div className="page">
        <h1>Log your 2026 games</h1>
        <p className="muted">
          <Link to="/auth">Sign in</Link> to log the games you were at this year.
        </p>
      </div>
    )
  }

  return (
    <div className="page">
      <div className="page-header">
        <h1>Log your 2026 games</h1>
      </div>
      <p className="muted small leaderboard-note">
        Were you there? Tap “I was there” on every game you went to this year — they go straight into your record,
        grounds and achievements.
      </p>

      <div className="log-past-summary card">
        <strong>
          {loggedThisSeason} {loggedThisSeason === 1 ? 'game' : 'games'} logged from 2026
        </strong>
        {!isPremium && (
          <span className="muted small">
            {freeLeft > 0 ? `${freeLeft} of ${FREE_MATCH_LIMIT} free logs left` : 'Free logs used'} ·{' '}
            <Link to="/premium">Premium = unlimited</Link>
          </span>
        )}
      </div>

      {supportedCounty ? (
        <div className="segmented">
          <button className={onlyMyCounty ? 'active' : ''} onClick={() => setOnlyMyCounty(true)}>
            {supportedCounty.name} games
          </button>
          <button className={!onlyMyCounty ? 'active' : ''} onClick={() => setOnlyMyCounty(false)}>
            All counties
          </button>
        </div>
      ) : (
        <p className="muted small">
          Tip: <Link to="/profile">choose your county</Link> to see your county's games first.
        </p>
      )}

      {error && <p className="error-text small">{error}</p>}
      {atLimit && (
        <Link to="/premium" className="card leaderboard-premium-banner">
          🔒 You've logged your 10 free games — go Premium to log the rest →
        </Link>
      )}

      {loading ? (
        <p className="muted">Loading 2026 games…</p>
      ) : shown.length === 0 ? (
        <p className="muted">No 2026 games found{onlyMyCounty && supportedCounty ? ` for ${supportedCounty.name}` : ''}.</p>
      ) : (
        byMonth.map((group) => (
          <section key={group.label} className="log-past-month">
            <h3>{group.label}</h3>
            <ul className="log-past-list">
              {group.games.map((g) => {
                const logged = attendance.has(g.id)
                return (
                  <li key={g.id} className={logged ? 'logged' : ''}>
                    <Link to={`/matches/${g.id}`} className="log-past-info">
                      <span className="muted small">
                        {new Date(g.played_at).toLocaleDateString('en-IE', { weekday: 'short', day: 'numeric', month: 'short' })}
                        {g.competition ? ` · ${g.competition}` : ''}
                      </span>
                      <strong>
                        {g.homeName} {g.home_score} – {g.away_score} {g.awayName}
                      </strong>
                      {g.groundName && <span className="muted small">{g.groundName}</span>}
                    </Link>
                    {logged ? (
                      <button className="btn btn-sm btn-outline" disabled={busyId === g.id} onClick={() => undoGame(g)}>
                        ✓ Logged
                      </button>
                    ) : (
                      <button
                        className="btn btn-sm btn-primary"
                        disabled={busyId === g.id || atLimit}
                        onClick={() => logGame(g)}
                      >
                        I was there
                      </button>
                    )}
                  </li>
                )
              })}
            </ul>
          </section>
        ))
      )}

      {unlocked && <AchievementUnlockedModal achievements={unlocked} onClose={() => setUnlocked(null)} />}
    </div>
  )
}
