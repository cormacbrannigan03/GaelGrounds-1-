-- Daily Trivia: 15 seconds per question, enforced by the server.
--
-- Before this, the app fetched all 8 questions up front and submitted every
-- answer at the end, so a timer could only live in the app -- and closing the
-- page reset it (see a question, google it, reopen, start fresh).
--
-- Now the quiz is served one question at a time:
--   * daily_trivia_state(p_start) -- page load / "Start": returns not_started,
--     the current question with the seconds left on its clock, or the
--     finished result. p_start = true starts the quiz.
--   * daily_trivia_answer(date, index, choice) -- records the answer to the
--     current question and serves the next one (or finishes the quiz).
-- Each question's clock starts when it is served (served_at). An answer that
-- arrives more than 15s (+3s grace for slow connections) after that counts as
-- a timeout (-1, wrong), whatever the app sent. Leaving and coming back
-- doesn't reset anything: the question that was on screen is marked timed
-- out and the quiz carries on from the next one.
--
-- The old get_daily_trivia / submit_daily_trivia stay for older app builds,
-- but submit is refused once a timed quiz has been started for that day.

create table public.daily_trivia_progress (
  user_id uuid not null references auth.users (id) on delete cascade,
  quiz_date date not null,
  question_ids uuid[] not null,
  answers smallint[] not null default '{}',
  served_at timestamptz not null default now(),
  primary key (user_id, quiz_date)
);

alter table public.daily_trivia_progress enable row level security;
revoke all on public.daily_trivia_progress from anon, authenticated;

-- Seconds allowed per question (answers get a further 3s grace for latency).
create or replace function public.trivia_seconds_per_question()
returns integer
language sql
immutable
set search_path = ''
as $$ select 15 $$;

-- Finished-quiz payload (same shape get_daily_trivia returns after playing).
create or replace function public.trivia_done_payload(p_uid uuid, p_date date)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_attempt public.daily_trivia_attempts;
  v_questions jsonb;
begin
  select * into v_attempt from public.daily_trivia_attempts where user_id = p_uid and quiz_date = p_date;
  if v_attempt.id is null then
    return null;
  end if;

  select jsonb_agg(
           jsonb_build_object(
             'id', q.id,
             'category', q.category,
             'question', q.question,
             'options', to_jsonb(q.options),
             'correct_index', q.correct_index
           )
           order by o.ord
         )
    into v_questions
  from unnest(v_attempt.question_ids) with ordinality as o(id, ord)
  join public.trivia_questions q on q.id = o.id;

  return jsonb_build_object(
    'state', 'done',
    'quiz_date', p_date,
    'questions', coalesce(v_questions, '[]'::jsonb),
    'attempt', jsonb_build_object(
      'answers', to_jsonb(v_attempt.answers),
      'score', v_attempt.score,
      'total', v_attempt.total
    )
  );
end;
$$;

-- Current-question payload for an in-progress quiz (no correct answer).
create or replace function public.trivia_question_payload(p_progress public.daily_trivia_progress)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_index integer := coalesce(array_length(p_progress.answers, 1), 0);
  v_q public.trivia_questions;
begin
  select * into v_q from public.trivia_questions where id = p_progress.question_ids[v_index + 1];
  return jsonb_build_object(
    'state', 'in_progress',
    'quiz_date', p_progress.quiz_date,
    'total', array_length(p_progress.question_ids, 1),
    'index', v_index,
    'seconds_left', greatest(
      0,
      public.trivia_seconds_per_question() - extract(epoch from (now() - p_progress.served_at))
    ),
    'question', jsonb_build_object(
      'id', v_q.id,
      'category', v_q.category,
      'question', v_q.question,
      'options', to_jsonb(v_q.options),
      'correct_index', null
    )
  );
end;
$$;

-- Score a completed progress row into daily_trivia_attempts.
create or replace function public.trivia_finish(p_progress public.daily_trivia_progress)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_correct smallint[];
  v_total integer := array_length(p_progress.question_ids, 1);
  v_score integer := 0;
begin
  select array_agg(q.correct_index order by o.ord)
    into v_correct
  from unnest(p_progress.question_ids) with ordinality as o(id, ord)
  join public.trivia_questions q on q.id = o.id;

  for i in 1..v_total loop
    if p_progress.answers[i] = v_correct[i] then
      v_score := v_score + 1;
    end if;
  end loop;

  insert into public.daily_trivia_attempts (user_id, quiz_date, question_ids, answers, score, total)
  values (p_progress.user_id, p_progress.quiz_date, p_progress.question_ids, p_progress.answers, v_score, v_total)
  on conflict (user_id, quiz_date) do nothing;

  delete from public.daily_trivia_progress
  where user_id = p_progress.user_id and quiz_date = p_progress.quiz_date;
end;
$$;

-- Record one answer (or a timeout) on a locked progress row; returns the
-- next payload. Shared by daily_trivia_state (timeouts) and _answer.
create or replace function public.trivia_record(p_progress public.daily_trivia_progress, p_choice smallint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_choice smallint := p_choice;
  v_next public.daily_trivia_progress;
begin
  if now() > p_progress.served_at + make_interval(secs => public.trivia_seconds_per_question() + 3) then
    v_choice := -1;
  end if;

  update public.daily_trivia_progress
     set answers = answers || v_choice,
         served_at = now()
   where user_id = p_progress.user_id and quiz_date = p_progress.quiz_date
  returning * into v_next;

  if array_length(v_next.answers, 1) >= array_length(v_next.question_ids, 1) then
    perform public.trivia_finish(v_next);
    return public.trivia_done_payload(v_next.user_id, v_next.quiz_date);
  end if;

  return public.trivia_question_payload(v_next);
end;
$$;

create or replace function public.daily_trivia_state(p_start boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_date date := public.trivia_today();
  v_done jsonb;
  v_progress public.daily_trivia_progress;
  v_ids uuid[];
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;

  v_done := public.trivia_done_payload(v_uid, v_date);
  if v_done is not null then
    return v_done;
  end if;

  select * into v_progress
  from public.daily_trivia_progress
  where user_id = v_uid and quiz_date = v_date
  for update;

  if v_progress.user_id is null then
    v_ids := public.daily_trivia_question_ids(v_date);
    if coalesce(array_length(v_ids, 1), 0) = 0 then
      raise exception 'no questions available' using errcode = '22023';
    end if;
    if not p_start then
      return jsonb_build_object(
        'state', 'not_started',
        'quiz_date', v_date,
        'total', array_length(v_ids, 1),
        'seconds_per_question', public.trivia_seconds_per_question()
      );
    end if;
    insert into public.daily_trivia_progress (user_id, quiz_date, question_ids)
    values (v_uid, v_date, v_ids)
    returning * into v_progress;
    return public.trivia_question_payload(v_progress);
  end if;

  -- Came back after the clock ran out: that question is a timeout.
  if now() > v_progress.served_at + make_interval(secs => public.trivia_seconds_per_question() + 3) then
    return public.trivia_record(v_progress, -1::smallint);
  end if;

  return public.trivia_question_payload(v_progress);
end;
$$;

create or replace function public.daily_trivia_answer(p_quiz_date date, p_index integer, p_choice smallint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_progress public.daily_trivia_progress;
  v_done jsonb;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  if p_choice is null or p_choice not between -1 and 3 then
    raise exception 'choice must be between -1 and 3' using errcode = '22023';
  end if;

  select * into v_progress
  from public.daily_trivia_progress
  where user_id = v_uid and quiz_date = p_quiz_date
  for update;

  if v_progress.user_id is null then
    v_done := public.trivia_done_payload(v_uid, p_quiz_date);
    if v_done is not null then
      return v_done;
    end if;
    raise exception 'quiz not started' using errcode = '22023';
  end if;

  -- A repeat or out-of-date answer (double tap, retry after a slow
  -- connection) doesn't move the quiz on -- just return where it is.
  if p_index <> coalesce(array_length(v_progress.answers, 1), 0) then
    return public.trivia_question_payload(v_progress);
  end if;

  return public.trivia_record(v_progress, p_choice);
end;
$$;

-- Internal helpers: callable only from the functions above.
revoke execute on function public.trivia_done_payload(uuid, date) from public, anon, authenticated;
revoke execute on function public.trivia_question_payload(public.daily_trivia_progress) from public, anon, authenticated;
revoke execute on function public.trivia_finish(public.daily_trivia_progress) from public, anon, authenticated;
revoke execute on function public.trivia_record(public.daily_trivia_progress, smallint) from public, anon, authenticated;

revoke execute on function public.daily_trivia_state(boolean) from public, anon;
revoke execute on function public.daily_trivia_answer(date, integer, smallint) from public, anon;
grant execute on function public.daily_trivia_state(boolean) to authenticated;
grant execute on function public.daily_trivia_answer(date, integer, smallint) to authenticated;

-- Old all-at-once submit (older app builds): refused once a timed quiz has
-- been started that day, so it can't be used to skip the clock.
create or replace function public.submit_daily_trivia(p_quiz_date date, p_answers smallint[])
returns jsonb
language plpgsql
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

  if exists (select 1 from public.daily_trivia_progress where user_id = v_uid and quiz_date = p_quiz_date) then
    raise exception 'quiz already started -- please update the app' using errcode = '22023';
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
