import { supabase } from './supabaseClient'
import type { TriviaLeaderboardRow, TriviaPeriod } from './trivia'

// Quiz leagues, FPL-style: create a league (private = join by code/link only,
// public = listed under "Browse public leagues"), share the code, and compete
// on Daily Trivia points. All rules live in the database RPCs
// (supabase/migrations/20261216010000_quiz_leagues.sql); mirrors
// QuizLeagueService.swift on iOS.

export type QuizLeague = {
  id: string
  name: string
  join_code: string
  member_count: number
  is_owner: boolean
  is_public: boolean
}

export type PublicQuizLeague = { id: string; name: string; member_count: number; is_member: boolean }

export const LEAGUE_JOIN_URL = 'https://app.gaelgrounds.ie/leaderboard?join='

function messageOf(error: { message?: string } | null, fallback: string) {
  const m = error?.message ?? ''
  // Our own RPC errors are written for people; anything else gets a fallback.
  return /league|code|characters|choose|creator|member|full|private/i.test(m) ? m : fallback
}

export async function fetchMyLeagues(): Promise<QuizLeague[]> {
  const { data, error } = await supabase.rpc('my_quiz_leagues')
  if (error) throw new Error(messageOf(error, "Couldn't load your leagues."))
  return data ?? []
}

export async function createLeague(name: string, isPublic: boolean): Promise<{ id: string; join_code: string }> {
  const { data, error } = await supabase.rpc('create_quiz_league', { p_name: name, p_is_public: isPublic })
  if (error) throw new Error(messageOf(error, "Couldn't create the league. Please try again."))
  return data as unknown as { id: string; join_code: string }
}

export async function joinLeagueByCode(code: string): Promise<{ id: string }> {
  const { data, error } = await supabase.rpc('join_quiz_league', { p_code: code })
  if (error) throw new Error(messageOf(error, "Couldn't join that league. Please try again."))
  return data as unknown as { id: string }
}

export async function joinPublicLeague(leagueId: string): Promise<{ id: string }> {
  const { data, error } = await supabase.rpc('join_public_quiz_league', { p_league_id: leagueId })
  if (error) throw new Error(messageOf(error, "Couldn't join that league. Please try again."))
  return data as unknown as { id: string }
}

export async function browsePublicLeagues(search: string): Promise<PublicQuizLeague[]> {
  const { data, error } = await supabase.rpc('browse_public_quiz_leagues', { p_search: search || null })
  if (error) throw new Error(messageOf(error, "Couldn't load public leagues."))
  return data ?? []
}

export async function fetchLeagueTable(leagueId: string, period: TriviaPeriod): Promise<TriviaLeaderboardRow[]> {
  const { data, error } = await supabase.rpc('quiz_league_table', { p_league_id: leagueId, p_period: period })
  if (error) throw new Error(messageOf(error, "Couldn't load the league table."))
  return data ?? []
}

export async function leaveLeague(leagueId: string) {
  const { error } = await supabase.rpc('leave_quiz_league', { p_league_id: leagueId })
  if (error) throw new Error(messageOf(error, "Couldn't leave the league."))
}

export async function deleteLeague(leagueId: string) {
  const { error } = await supabase.rpc('delete_quiz_league', { p_league_id: leagueId })
  if (error) throw new Error(messageOf(error, "Couldn't delete the league."))
}

export async function setLeaguePublic(leagueId: string, isPublic: boolean) {
  const { error } = await supabase.rpc('set_quiz_league_public', { p_league_id: leagueId, p_is_public: isPublic })
  if (error) throw new Error(messageOf(error, "Couldn't update the league."))
}

export async function reportLeague(leagueId: string) {
  const { error } = await supabase.rpc('report_quiz_league', { p_league_id: leagueId, p_reason: 'Reported from the app' })
  if (error) throw new Error(messageOf(error, "Couldn't send the report."))
}
