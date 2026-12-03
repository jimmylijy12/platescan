-- In-app feedback submissions, viewed directly in the Supabase Table Editor
-- instead of arriving as email. Keyed on the same anonymous per-install
-- device id used elsewhere (see analyze_food_usage) — no real user identity
-- required, since most sign-ins (Apple/Google) never create a real Supabase
-- session.
--
-- RLS only grants INSERT to the anon role: the app's publishable key can
-- submit feedback but can never read, update, or delete any row, including
-- its own. Reading happens only via the dashboard or the service role.

create table if not exists public.feedback (
  id uuid primary key default gen_random_uuid(),
  device_id text not null,
  message text not null,
  app_version text,
  os_version text,
  device_model text,
  created_at timestamptz not null default now()
);

alter table public.feedback enable row level security;

create policy "Anyone can submit feedback"
  on public.feedback
  for insert
  to anon
  with check (true);
