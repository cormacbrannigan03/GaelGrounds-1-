-- The 2027 National League fixtures were inserted with match_date and
-- throw_in_time but without played_at, which is what both apps use to list
-- and order fixtures, and without the competition label the match cards
-- show. Same convention as earlier seasons: played_at = date + throw-in,
-- stored as UTC (all 2027 league rounds fall before Irish summer time
-- starts on 28 March 2027, so Irish local time = UTC). Rows whose throw-in
-- time hasn't been confirmed keep played_at null rather than a made-up time.
update public.matches m
set played_at = case
      when m.throw_in_time is not null
        then (m.match_date + m.throw_in_time) at time zone 'UTC'
      else m.played_at
    end,
    competition = coalesce(m.competition, c.name)
from public.competitions c
where c.id = m.competition_id
  and m.season = 2027
  and m.source_provider = 'public_sources'
  and m.played_at is null;
