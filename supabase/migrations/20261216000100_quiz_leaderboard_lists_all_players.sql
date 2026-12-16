-- Step 2: quiz leaderboards list everyone who plays (after the notice that
-- playing puts your display name and score on the quiz leaderboards), unless
-- they've hidden themselves in Profile. Attempts from before the notice are
-- only listed for players who had explicitly opted in.
-- The check-in leaderboards are unchanged: Premium AND leaderboard_opt_in.
alter table public.daily_trivia_attempts
  alter column listed_on_leaderboard set default true;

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
  where not p.hide_from_quiz_leaderboard
    and (a.listed_on_leaderboard or p.leaderboard_opt_in)
    and a.quiz_date between b.from_date and b.today
  group by a.user_id, p.display_name
  order by sum(a.score) desc, count(*) asc, min(a.created_at) asc
  limit 100
$$;
