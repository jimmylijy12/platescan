-- Per-device daily request cap for the analyze-food Edge Function.
-- Most users never get a real Supabase Auth session in this app (Apple/Google
-- sign-in are local-only), so this can't be a per-user limit — it's keyed on
-- an anonymous per-install device id the client generates and sends itself.
-- RLS is enabled with no policies: only the service role (used by the Edge
-- Function) can touch this table, never client keys.

create table if not exists public.analyze_food_usage (
  device_id text not null,
  day date not null default current_date,
  request_count int not null default 0,
  primary key (device_id, day)
);

alter table public.analyze_food_usage enable row level security;

create or replace function public.increment_analyze_food_usage(p_device_id text)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  new_count int;
begin
  insert into public.analyze_food_usage (device_id, day, request_count)
  values (p_device_id, current_date, 1)
  on conflict (device_id, day)
  do update set request_count = analyze_food_usage.request_count + 1
  returning request_count into new_count;

  return new_count;
end;
$$;
