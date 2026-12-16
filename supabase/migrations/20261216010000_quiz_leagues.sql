-- Quiz leagues, FPL-style: anyone signed in can create a league and choose
-- whether it's private (join only with its 6-char code / link) or public
-- (listed under "Browse public leagues" for anyone to join; the code works
-- too). The creator can switch it later. Each league has its own daily /
-- weekly / all-time Daily Trivia table, visible to its members.
--
-- Joining a league is the member's consent to show their display name and
-- quiz scores to that league's other members (the join screen says so), so
-- league tables include every member and every attempt, independent of the
-- public quiz boards' hide_from_quiz_leaderboard switch.
--
-- Tables are locked down (RLS on, no direct grants); everything goes through
-- the security-definer RPCs below, which check membership.

create table public.quiz_leagues (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 3 and 40),
  join_code text not null unique check (join_code ~ '^[A-HJ-NP-Z2-9]{6}$'),
  is_public boolean not null default false,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.quiz_league_members (
  league_id uuid not null references public.quiz_leagues (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (league_id, user_id)
);
create index quiz_league_members_user_idx on public.quiz_league_members (user_id);
create index quiz_leagues_public_idx on public.quiz_leagues (is_public) where is_public;

alter table public.quiz_leagues enable row level security;
alter table public.quiz_league_members enable row level security;
revoke all on public.quiz_leagues from anon, authenticated;
revoke all on public.quiz_league_members from anon, authenticated;

-- Code alphabet skips 0/O and 1/I so codes are easy to read out and type.
create or replace function public.quiz_league_new_code()
returns text
language plpgsql
volatile
set search_path = ''
as $$
declare
  alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  code text;
begin
  loop
    code := '';
    for i in 1..6 loop
      code := code || substr(alphabet, 1 + floor(random() * length(alphabet))::int, 1);
    end loop;
    exit when not exists (select 1 from public.quiz_leagues where join_code = code);
  end loop;
  return code;
end;
$$;
revoke all on function public.quiz_league_new_code() from public, anon, authenticated;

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

-- Shared by join-by-code and join-public: enforces the membership caps.
create or replace function public.quiz_league_add_member(p_league public.quiz_leagues, p_uid uuid)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  v_league public.quiz_leagues := p_league;
  v_uid uuid := p_uid;
begin
  if exists (select 1 from public.quiz_league_members where league_id = v_league.id and user_id = v_uid) then
    return jsonb_build_object('id', v_league.id, 'name', v_league.name, 'join_code', v_league.join_code,
                              'is_public', v_league.is_public);
  end if;
  if (select count(*) from public.quiz_league_members where user_id = v_uid) >= 20 then
    raise exception 'You can be in up to 20 leagues' using errcode = '22023';
  end if;
  if (select count(*) from public.quiz_league_members where league_id = v_league.id) >= 200 then
    raise exception 'This league is full' using errcode = '22023';
  end if;

  insert into public.quiz_league_members (league_id, user_id)
  values (v_league.id, v_uid)
  on conflict do nothing;

  return jsonb_build_object('id', v_league.id, 'name', v_league.name, 'join_code', v_league.join_code,
                            'is_public', v_league.is_public);
end;
$$;
revoke all on function public.quiz_league_add_member(public.quiz_leagues, uuid) from public, anon, authenticated;

create or replace function public.join_quiz_league(p_code text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_league public.quiz_leagues;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  select * into v_league from public.quiz_leagues where join_code = upper(btrim(coalesce(p_code, '')));
  if v_league.id is null then
    raise exception 'No league found with that code' using errcode = 'P0002';
  end if;
  return public.quiz_league_add_member(v_league, v_uid);
end;
$$;

-- Public leagues can be joined straight from the browse list, no code needed.
create or replace function public.join_public_quiz_league(p_league_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_league public.quiz_leagues;
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  select * into v_league from public.quiz_leagues where id = p_league_id and is_public;
  if v_league.id is null then
    raise exception 'That league is private or no longer exists' using errcode = 'P0002';
  end if;
  return public.quiz_league_add_member(v_league, v_uid);
end;
$$;

create or replace function public.set_quiz_league_public(p_league_id uuid, p_is_public boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  update public.quiz_leagues set is_public = coalesce(p_is_public, false)
   where id = p_league_id and created_by = auth.uid();
  if not found then
    raise exception 'Only the league''s creator can change this' using errcode = '42501';
  end if;
end;
$$;

-- Browse list: public leagues by size, optionally filtered by name.
create or replace function public.browse_public_quiz_leagues(p_search text default null)
returns table (id uuid, name text, member_count integer, is_member boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select l.id, l.name,
         (select count(*) from public.quiz_league_members m where m.league_id = l.id)::integer as member_count,
         exists (select 1 from public.quiz_league_members m where m.league_id = l.id and m.user_id = auth.uid())
  from public.quiz_leagues l
  where l.is_public
    and (coalesce(btrim(p_search), '') = '' or l.name ilike '%' || btrim(p_search) || '%')
  order by member_count desc, l.created_at asc
  limit 50;
$$;

-- Leaving: the last member leaving deletes the league.
create or replace function public.leave_quiz_league(p_league_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  delete from public.quiz_league_members where league_id = p_league_id and user_id = v_uid;
  delete from public.quiz_leagues l
   where l.id = p_league_id
     and not exists (select 1 from public.quiz_league_members m where m.league_id = l.id);
end;
$$;

create or replace function public.delete_quiz_league(p_league_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  delete from public.quiz_leagues where id = p_league_id and created_by = v_uid;
  if not found then
    raise exception 'Only the league''s creator can delete it' using errcode = '42501';
  end if;
end;
$$;

create or replace function public.my_quiz_leagues()
returns table (id uuid, name text, join_code text, member_count integer, is_owner boolean, is_public boolean)
language sql
stable
security definer
set search_path = ''
as $$
  select l.id, l.name, l.join_code,
         (select count(*) from public.quiz_league_members m2 where m2.league_id = l.id)::integer,
         l.created_by = auth.uid(),
         l.is_public
  from public.quiz_league_members m
  join public.quiz_leagues l on l.id = m.league_id
  where m.user_id = auth.uid()
  order by m.joined_at;
$$;

-- League table: every member, 0 points if they haven't played in the period.
create or replace function public.quiz_league_table(p_league_id uuid, p_period text)
returns table (user_id uuid, display_name text, points integer, quizzes_played integer, perfect_scores integer)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_today date := public.trivia_today();
  v_from date;
begin
  if not exists (select 1 from public.quiz_league_members
                  where league_id = p_league_id and quiz_league_members.user_id = auth.uid()) then
    raise exception 'Not a member of this league' using errcode = '42501';
  end if;
  v_from := case p_period
              when 'daily' then v_today
              when 'weekly' then date_trunc('week', v_today::timestamp)::date
              when 'all_time' then date '-infinity'
            end;
  if v_from is null then
    raise exception 'Unknown period %', p_period using errcode = '22023';
  end if;

  return query
    select m.user_id,
           coalesce(p.display_name, 'Anonymous'),
           coalesce(sum(a.score), 0)::integer,
           count(a.id)::integer,
           (count(a.id) filter (where a.score = a.total))::integer
    from public.quiz_league_members m
    left join public.user_profiles p on p.id = m.user_id
    left join public.daily_trivia_attempts a
      on a.user_id = m.user_id and a.quiz_date between v_from and v_today
    where m.league_id = p_league_id
    group by m.user_id, p.display_name, m.joined_at
    order by coalesce(sum(a.score), 0) desc, count(a.id) asc, m.joined_at asc;
end;
$$;

revoke all on function public.create_quiz_league(text, boolean) from public, anon;
revoke all on function public.join_quiz_league(text) from public, anon;
revoke all on function public.join_public_quiz_league(uuid) from public, anon;
revoke all on function public.set_quiz_league_public(uuid, boolean) from public, anon;
revoke all on function public.browse_public_quiz_leagues(text) from public, anon;
revoke all on function public.leave_quiz_league(uuid) from public, anon;
revoke all on function public.delete_quiz_league(uuid) from public, anon;
revoke all on function public.my_quiz_leagues() from public, anon;
revoke all on function public.quiz_league_table(uuid, text) from public, anon;
grant execute on function public.create_quiz_league(text, boolean) to authenticated;
grant execute on function public.join_quiz_league(text) to authenticated;
grant execute on function public.join_public_quiz_league(uuid) to authenticated;
grant execute on function public.set_quiz_league_public(uuid, boolean) to authenticated;
grant execute on function public.browse_public_quiz_leagues(text) to authenticated;
grant execute on function public.leave_quiz_league(uuid) to authenticated;
grant execute on function public.delete_quiz_league(uuid) to authenticated;
grant execute on function public.my_quiz_leagues() to authenticated;
grant execute on function public.quiz_league_table(uuid, text) to authenticated;
