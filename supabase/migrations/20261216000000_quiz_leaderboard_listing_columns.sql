-- Step 1 of making quiz leaderboards list every player (playing = consent,
-- with a notice shown before the first question and an opt-out in Profile).
-- Safe to apply before the clients ship: nothing reads these yet.
--
-- hide_from_quiz_leaderboard: the Profile opt-out ("Show me on quiz
--   leaderboards", on by default).
-- listed_on_leaderboard: whether this attempt was made after the player was
--   told it would be listed. Defaults to false here so attempts made before
--   the notice existed are never published without consent; step 2 flips
--   the default to true once the notice is live.
alter table public.user_profiles
  add column if not exists hide_from_quiz_leaderboard boolean not null default false;

alter table public.daily_trivia_attempts
  add column if not exists listed_on_leaderboard boolean not null default false;
