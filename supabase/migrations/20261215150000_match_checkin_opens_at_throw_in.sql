-- A match check-in means "I was there": allowed while the game is live at
-- the ground or any time afterwards, never before throw-in. Restrictive, so
-- it is ANDed with the existing ownership and free-tier policies, and it
-- applies to every client (website, current and older iOS builds).
create policy "check-in opens at throw-in"
  on public.user_match_attendance
  as restrictive
  for insert
  to authenticated
  with check (
    exists (
      select 1 from public.matches m
      where m.id = match_id
        and m.played_at is not null
        and m.played_at <= now()
    )
  );
