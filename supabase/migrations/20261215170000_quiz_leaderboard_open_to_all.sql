-- Quiz leaderboards are open to every account that has opted in; Premium is
-- no longer required for them. The check-in leaderboards (overall, county,
-- province, medal tiers -- built client-side in src/lib/leaderboard.ts and
-- LeaderboardView.swift) keep requiring Premium AND opt-in.
-- leaderboard_opt_in remains mandatory here: it is the explicit consent to
-- public listing that App Store guideline 5.1.2 requires.
create or replace function public.trivia_leaderboard(p_period text)
returns table (
  user_id uuid,
  display_name text,
  points integer,
  quizzes_played integer,
  perfect_scores integer
)
language sql
stable
security definer
set search_path = ''
as $$
  with bounds as (
    select public.trivia_today() as today,
           case p_period
             when 'daily' then public.trivia_today()
             when 'weekly' then date_trunc('week', public.trivia_today()::timestamp)::date
             when 'all_time' then date '-infinity'
           end as from_date
  )
  select a.user_id,
         coalesce(p.display_name, 'Anonymous'),
         sum(a.score)::integer,
         count(*)::integer,
         (count(*) filter (where a.score = a.total))::integer
  from public.daily_trivia_attempts a
  join public.user_profiles p on p.id = a.user_id
  cross join bounds b
  where p.leaderboard_opt_in
    and a.quiz_date between b.from_date and b.today
  group by a.user_id, p.display_name
  order by sum(a.score) desc, count(*) asc, min(a.created_at) asc
  limit 100
$$;
