-- Referral event: 18 Dec 2026 00:00 IST to 20 Dec 2026 00:00 IST. Run once.
create table if not exists event_settings(id int primary key, starts timestamptz not null, ends timestamptz not null);
insert into event_settings values (1, '2026-12-18 00:00:00+05:30', '2026-12-20 00:00:00+05:30') on conflict (id) do nothing;
create table if not exists event_excluded(telegram_id bigint primary key);
create table if not exists event_winners(rank int primary key, user_id uuid unique not null references profiles(id), refs int not null, prize numeric not null);
alter table event_settings enable row level security; alter table event_excluded enable row level security; alter table event_winners enable row level security;
revoke all on event_settings, event_excluded, event_winners from anon, authenticated;

-- All verified referrals to date (up to the event end). Ties: whoever reached the count first.
create or replace function event_board() returns table(rank int, user_id uuid, name text, refs int) language sql stable as $$
  select (row_number() over (order by count(*) desc, max(c.mining_paid_at), r.id))::int, r.id,
         coalesce(nullif(r.username,''), r.first_name, 'Member'), count(*)::int
  from profiles c join profiles r on r.id = c.referred_by, event_settings e
  where c.mining_paid_at < e.ends and r.telegram_id not in (select telegram_id from event_excluded)
  group by r.id order by 1 limit 10 $$;

create or replace function event_finalize() returns void language plpgsql as $$
begin
  perform pg_advisory_xact_lock(771001);
  if now() < (select ends from event_settings where id = 1) or exists(select 1 from event_winners) then return; end if;
  insert into event_winners(rank, user_id, refs, prize)
    select b.rank, b.user_id, b.refs, case b.rank when 1 then 10000 when 2 then 5000 when 3 then 2500 else 1000 end from event_board() b;
  update profiles p set app_balance = p.app_balance + w.prize from event_winners w where w.user_id = p.id;
  insert into transactions(user_id, type, amount) select user_id, 'event', prize from event_winners;
end $$;

create or replace function event_state(uid uuid) returns jsonb language plpgsql as $$
declare e event_settings;
begin
  select * into e from event_settings where id = 1;
  if now() >= e.ends then perform event_finalize(); return null; end if;
  return jsonb_build_object('starts', e.starts, 'ends', e.ends, 'now', now(),
    'top', (select coalesce(jsonb_agg(jsonb_build_object('rank', b.rank, 'name', b.name, 'refs', b.refs, 'me', b.user_id = uid) order by b.rank), '[]'::jsonb) from event_board() b));
end $$;
revoke all on function event_board(), event_finalize(), event_state(uuid) from public, anon, authenticated;

-- Pays the prizes automatically even if nobody opens the app.
create extension if not exists pg_cron;
select cron.schedule('krg-event-finalize', '* * * * *', 'select event_finalize()');
