-- App Store guideline 1.2 (user-generated content): public league names are
-- visible to everyone, so (a) obviously offensive names are refused, and
-- (b) any league can be reported. Reports land in quiz_league_reports for the
-- GaelGrounds team to review (RLS on, no client access).

create table public.quiz_league_reports (
  id uuid primary key default gen_random_uuid(),
  league_id uuid not null references public.quiz_leagues (id) on delete cascade,
  reporter_id uuid references auth.users (id) on delete set null,
  reason text check (reason is null or char_length(reason) <= 500),
  created_at timestamptz not null default now(),
  unique (league_id, reporter_id)
);
alter table public.quiz_league_reports enable row level security;
revoke all on public.quiz_league_reports from anon, authenticated;

create or replace function public.quiz_league_name_allowed(p_name text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  -- Whole words only (\m = start of word), so real club/place names such as
  -- Dicksboro or Scunthorpe aren't caught.
  select not (lower(coalesce(p_name, ''))
              ~ '\m(fuck|shit|cunt|bitch|bastard|wank|twat|slut|whore|nigg|faggot|retard|spastic|bollix|bollox|pussy|rapist|nazi|hitler)');
$$;
revoke all on function public.quiz_league_name_allowed(text) from public, anon, authenticated;

alter table public.quiz_leagues
  add constraint quiz_leagues_name_allowed check (public.quiz_league_name_allowed(name));

-- Same create function as 20261216010000_quiz_leagues.sql, plus a friendly
-- message when the name filter refuses a name.
create or replace function public.create_quiz_league(p_name text, p_is_public boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_league public.quiz_leagues;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  if char_length(v_name) not between 3 and 40 then
    raise exception 'League names must be 3 to 40 characters' using errcode = '22023';
  end if;
  if not public.quiz_league_name_allowed(v_name) then
    raise exception 'Please choose a different league name' using errcode = '22023';
  end if;
  if (select count(*) from public.quiz_leagues where created_by = v_uid) >= 10 then
    raise exception 'You can create up to 10 leagues' using errcode = '22023';
  end if;

  insert into public.quiz_leagues (name, join_code, created_by, is_public)
  values (v_name, public.quiz_league_new_code(), v_uid, coalesce(p_is_public, false))
  returning * into v_league;

  insert into public.quiz_league_members (league_id, user_id) values (v_league.id, v_uid);

  return jsonb_build_object('id', v_league.id, 'name', v_league.name, 'join_code', v_league.join_code,
                            'is_public', v_league.is_public);
end;
$$;

create or replace function public.report_quiz_league(p_league_id uuid, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  if not exists (select 1 from public.quiz_leagues where id = p_league_id) then
    raise exception 'League not found' using errcode = 'P0002';
  end if;
  insert into public.quiz_league_reports (league_id, reporter_id, reason)
  values (p_league_id, auth.uid(), nullif(left(btrim(coalesce(p_reason, '')), 500), ''))
  on conflict (league_id, reporter_id) do nothing;
end;
$$;
revoke all on function public.report_quiz_league(uuid, text) from public, anon;
grant execute on function public.report_quiz_league(uuid, text) to authenticated;
