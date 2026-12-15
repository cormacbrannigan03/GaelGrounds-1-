-- Daily Trivia: one five-question GAA quiz per day, the same for everyone,
-- playable once per user per day (Irish time). Answers never reach the
-- client before submission: trivia_questions has no client access at all,
-- and the only way in or out is the security-definer functions below, so
-- the once-a-day rule and the scoring both hold server-side for web and iOS
-- alike rather than relying on either client.

create table public.trivia_questions (
  id uuid primary key default gen_random_uuid(),
  position integer not null unique check (position >= 0),
  category text not null,
  question text not null unique,
  options text[] not null check (array_length(options, 1) = 4),
  correct_index smallint not null check (correct_index between 0 and 3),
  created_at timestamptz not null default now()
);

alter table public.trivia_questions enable row level security;
revoke all on public.trivia_questions from anon, authenticated;

create table public.daily_trivia_attempts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  quiz_date date not null,
  question_ids uuid[] not null,
  answers smallint[] not null,
  score smallint not null,
  total smallint not null,
  created_at timestamptz not null default now(),
  unique (user_id, quiz_date)
);

create index daily_trivia_attempts_quiz_date_idx on public.daily_trivia_attempts (quiz_date);

alter table public.daily_trivia_attempts enable row level security;
revoke all on public.daily_trivia_attempts from anon, authenticated;
grant select on public.daily_trivia_attempts to authenticated;

create policy "Users can read their own trivia attempts"
  on public.daily_trivia_attempts for select
  to authenticated
  using (user_id = (select auth.uid()));

-- The quiz day rolls over at midnight in Ireland, not UTC.
create function public.trivia_today()
returns date
language sql
stable
set search_path = ''
as $$
  select (now() at time zone 'Europe/Dublin')::date
$$;

-- Five consecutive questions per day, walking the bank in `position` order
-- from launch day, so nothing repeats until every question has been used.
create function public.daily_trivia_question_ids(p_date date)
returns uuid[]
language sql
stable
security definer
set search_path = ''
as $$
  with ranked as (
    select id,
           (row_number() over (order by position) - 1)::integer as rn,
           (count(*) over ())::integer as n
    from public.trivia_questions
  ),
  bounds as (
    select ((((p_date - date '2026-12-15') * 5) % n) + n) % n as start, n
    from ranked
    limit 1
  )
  select array_agg(r.id order by (r.rn - b.start + b.n) % b.n)
  from ranked r
  cross join bounds b
  where (r.rn - b.start + b.n) % b.n < 5
$$;

-- Today's questions without answers, or -- once played -- the stored
-- attempt plus the correct answers so the client can show a review.
create function public.get_daily_trivia()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_date date := public.trivia_today();
  v_attempt public.daily_trivia_attempts;
  v_ids uuid[];
  v_questions jsonb;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  select * into v_attempt
  from public.daily_trivia_attempts
  where user_id = v_uid and quiz_date = v_date;

  v_ids := coalesce(v_attempt.question_ids, public.daily_trivia_question_ids(v_date));

  select jsonb_agg(
           jsonb_build_object(
             'id', q.id,
             'category', q.category,
             'question', q.question,
             'options', to_jsonb(q.options),
             'correct_index', case when v_attempt.id is not null then q.correct_index end
           )
           order by o.ord
         )
    into v_questions
  from unnest(v_ids) with ordinality as o(id, ord)
  join public.trivia_questions q on q.id = o.id;

  return jsonb_build_object(
    'quiz_date', v_date,
    'questions', coalesce(v_questions, '[]'::jsonb),
    'attempt', case
      when v_attempt.id is null then null
      else jsonb_build_object(
        'answers', to_jsonb(v_attempt.answers),
        'score', v_attempt.score,
        'total', v_attempt.total
      )
    end
  );
end;
$$;

-- Scores and records an attempt. p_quiz_date may be today or yesterday so
-- someone who opened the quiz just before midnight can still submit it.
create function public.submit_daily_trivia(p_quiz_date date, p_answers smallint[])
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := public.trivia_today();
  v_ids uuid[];
  v_correct smallint[];
  v_total integer;
  v_score integer := 0;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  if p_quiz_date is null or p_quiz_date not in (v_today, v_today - 1) then
    raise exception 'quiz date % is not open', p_quiz_date using errcode = '22023';
  end if;

  v_ids := public.daily_trivia_question_ids(p_quiz_date);
  v_total := coalesce(array_length(v_ids, 1), 0);

  if v_total = 0 then
    raise exception 'no questions available' using errcode = '22023';
  end if;

  if coalesce(array_length(p_answers, 1), 0) <> v_total
     or exists (select 1 from unnest(p_answers) as a where a is null or a not between 0 and 3) then
    raise exception 'expected % answers between 0 and 3', v_total using errcode = '22023';
  end if;

  select array_agg(q.correct_index order by o.ord)
    into v_correct
  from unnest(v_ids) with ordinality as o(id, ord)
  join public.trivia_questions q on q.id = o.id;

  for i in 1..v_total loop
    if p_answers[i] = v_correct[i] then
      v_score := v_score + 1;
    end if;
  end loop;

  insert into public.daily_trivia_attempts (user_id, quiz_date, question_ids, answers, score, total)
  values (v_uid, p_quiz_date, v_ids, p_answers, v_score, v_total)
  on conflict (user_id, quiz_date) do nothing;

  if not found then
    raise exception 'already played' using errcode = '23505';
  end if;

  return jsonb_build_object(
    'quiz_date', p_quiz_date,
    'score', v_score,
    'total', v_total,
    'answers', to_jsonb(p_answers),
    'correct', to_jsonb(v_correct)
  );
end;
$$;

-- Daily / weekly (Monday-start, Irish time) / all-time quiz rankings. Same
-- visibility rule as the rest of the leaderboard: only premium players who
-- have explicitly opted in (App Store guideline 5.1.2) are ever returned.
create function public.trivia_leaderboard(p_period text)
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
  where p.is_premium
    and p.leaderboard_opt_in
    and a.quiz_date between b.from_date and b.today
  group by a.user_id, p.display_name
  order by sum(a.score) desc, count(*) asc, min(a.created_at) asc
  limit 100
$$;

revoke all on function public.daily_trivia_question_ids(date) from public, anon, authenticated;
revoke all on function public.get_daily_trivia() from public, anon;
revoke all on function public.submit_daily_trivia(date, smallint[]) from public, anon;
revoke all on function public.trivia_leaderboard(text) from public;
grant execute on function public.get_daily_trivia() to authenticated;
grant execute on function public.submit_daily_trivia(date, smallint[]) to authenticated;
grant execute on function public.trivia_leaderboard(text) to anon, authenticated;
grant execute on function public.trivia_today() to anon, authenticated;
