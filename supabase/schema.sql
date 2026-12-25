-- KRAG schema. Run once in Supabase > SQL Editor, then run seed_levels.sql.
-- Security model: the browser NEVER talks to Supabase. Only the Vercel API (service_role key) does.
-- RLS is enabled with no policies, and anon/authenticated are revoked, so the public anon key can read nothing.
create extension if not exists pgcrypto;

create table config(key text primary key, value numeric not null);
insert into config values ('checkin_reward',50),('max_mining_hours',8),('min_withdraw',10000),('withdraw_hold_pct',25),('ref_percent',10);

create table levels(level int primary key, hold numeric not null, daily numeric not null);

create table profiles(
  id uuid primary key default gen_random_uuid(),
  telegram_id bigint unique not null,
  username text, first_name text,
  referred_by uuid references profiles(id),
  app_balance numeric(24,6) not null default 0 check (app_balance >= 0),
  mining_pending numeric(24,6) not null default 0,
  mining_since timestamptz not null default now(),
  wallet_address text unique,
  onchain_balance numeric(24,6) not null default 0,
  onchain_checked_at timestamptz,
  last_checkin date,
  created_at timestamptz not null default now());

create table tasks(id text primary key, title text not null, reward numeric not null, icon text default 'tasks',
  kind text not null check (kind in ('telegram','link')), target text, url text, active boolean not null default false, sort int default 0);
create table user_tasks(user_id uuid references profiles(id) on delete cascade, task_id text references tasks(id),
  claimed_at timestamptz default now(), primary key (user_id, task_id));
create table transactions(id bigserial primary key, user_id uuid not null references profiles(id) on delete cascade,
  type text not null, amount numeric(24,6) not null, status text not null default 'Completed', note text,
  ref_user uuid, created_at timestamptz not null default now());
create index on transactions(user_id, id desc);
create table withdrawals(id bigserial primary key, user_id uuid not null references profiles(id), amount numeric(24,6) not null,
  address text not null, status text not null default 'Pending', tx_hash text, created_at timestamptz default now(), updated_at timestamptz default now());

-- Sample tasks: EDIT the placeholders, then set active = true.
insert into tasks(id,title,reward,icon,kind,target,url,sort) values
 ('join_channel','Join official Telegram channel',250,'tg','telegram','@YOUR_CHANNEL','https://t.me/YOUR_CHANNEL',1),
 ('join_group','Join official Telegram group',250,'crew','telegram','@YOUR_GROUP','https://t.me/YOUR_GROUP',2),
 ('follow_x','Follow project updates on X',150,'home','link',null,'https://x.com/YOUR_HANDLE',3);

create or replace function cfg(k text) returns numeric language sql stable as $$ select value from config where key = k $$;
create or replace function level_of(bal numeric) returns int language sql stable as $$ select coalesce(max(level),1) from levels where hold <= bal $$;
create or replace function rate_hr(bal numeric) returns numeric language sql stable as $$ select daily/24 from levels where level = level_of(bal) $$;
-- Unclaimed = banked (pending) + time since last settle at the CURRENT level's rate, capped at max_mining_hours of production.
create or replace function unclaimed(p profiles) returns numeric language sql stable as $$
  select least(p.mining_pending + extract(epoch from now() - p.mining_since)/3600 * rate_hr(p.onchain_balance),
               cfg('max_mining_hours') * rate_hr(p.onchain_balance)) $$;

create or replace function upsert_user(tid bigint, uname text, fname text, ref_tid bigint) returns uuid language plpgsql as $$
declare v uuid; r uuid;
begin
  select id into v from profiles where telegram_id = tid;
  if v is null then
    if ref_tid is not null and ref_tid <> tid then select id into r from profiles where telegram_id = ref_tid; end if;
    insert into profiles(telegram_id, username, first_name, referred_by) values (tid, uname, fname, r)
      on conflict (telegram_id) do update set username = excluded.username returning id into v;
  else update profiles set username = uname, first_name = fname where id = v; end if;
  return v;
end $$;

create or replace function claim_mining(uid uuid) returns numeric language plpgsql as $$
declare p profiles; amt numeric; bonus numeric;
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  amt := round(unclaimed(p), 6);
  if amt <= 0 then raise exception 'NOTHING_TO_CLAIM'; end if;
  update profiles set app_balance = app_balance + amt, mining_pending = 0, mining_since = now() where id = uid;
  insert into transactions(user_id, type, amount) values (uid, 'mining', amt);
  if p.referred_by is not null then
    bonus := round(amt * cfg('ref_percent') / 100, 6);
    if bonus > 0 then
      update profiles set app_balance = app_balance + bonus where id = p.referred_by;
      insert into transactions(user_id, type, amount, ref_user) values (p.referred_by, 'referral', bonus, uid);
    end if;
  end if;
  return amt;
end $$;

create or replace function claim_checkin(uid uuid) returns numeric language plpgsql as $$
declare p profiles; amt numeric := cfg('checkin_reward'); today date := (now() at time zone 'utc')::date;
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  if p.last_checkin = today then raise exception 'ALREADY_CLAIMED'; end if;
  update profiles set last_checkin = today, app_balance = app_balance + amt where id = uid;
  insert into transactions(user_id, type, amount) values (uid, 'checkin', amt);
  return amt;
end $$;

create or replace function claim_task(uid uuid, tid text) returns numeric language plpgsql as $$
declare r numeric;
begin
  select reward into r from tasks where id = tid and active;
  if r is null then raise exception 'NO_TASK'; end if;
  begin insert into user_tasks(user_id, task_id) values (uid, tid);
  exception when unique_violation then raise exception 'ALREADY_CLAIMED'; end;
  update profiles set app_balance = app_balance + r where id = uid;
  insert into transactions(user_id, type, amount) values (uid, 'task', r);
  return r;
end $$;

-- Wallet changes first bank pending mining at the OLD rate, so a level change never rewrites history.
create or replace function set_wallet(uid uuid, addr text, bal numeric) returns void language plpgsql as $$
declare p profiles;
begin
  select * into p from profiles where id = uid for update;
  update profiles set mining_pending = unclaimed(p), mining_since = now(), wallet_address = addr,
    onchain_balance = bal, onchain_checked_at = now() where id = uid;
exception when unique_violation then raise exception 'WALLET_IN_USE';
end $$;

create or replace function set_onchain(uid uuid, bal numeric) returns void language plpgsql as $$
declare p profiles;
begin
  select * into p from profiles where id = uid for update;
  update profiles set mining_pending = unclaimed(p), mining_since = now(), onchain_balance = bal, onchain_checked_at = now() where id = uid;
end $$;

create or replace function clear_wallet(uid uuid) returns void language plpgsql as $$
declare p profiles;
begin
  select * into p from profiles where id = uid for update;
  update profiles set mining_pending = unclaimed(p), mining_since = now(), wallet_address = null, onchain_balance = 0, onchain_checked_at = null where id = uid;
end $$;

create or replace function request_withdrawal(uid uuid, amt numeric) returns bigint language plpgsql as $$
declare p profiles; wid bigint;
begin
  select * into p from profiles where id = uid for update;
  if p.wallet_address is null then raise exception 'WALLET_REQUIRED'; end if;
  if amt < cfg('min_withdraw') then raise exception 'BELOW_MINIMUM'; end if;
  if exists(select 1 from withdrawals where user_id = uid and status = 'Pending') then raise exception 'PENDING_EXISTS'; end if;
  if p.app_balance < amt then raise exception 'INSUFFICIENT_BALANCE'; end if;
  -- verified on-chain holding must be at least withdraw_hold_pct % of the amount (checked now, at submit time only)
  if p.onchain_balance < amt * cfg('withdraw_hold_pct') / 100 then raise exception 'HOLDING_TOO_LOW'; end if;
  update profiles set app_balance = app_balance - amt where id = uid;   -- deducted at once, refunded if the admin rejects
  insert into withdrawals(user_id, amount, address) values (uid, amt, p.wallet_address) returning id into wid;
  insert into transactions(user_id, type, amount, status, note) values (uid, 'withdrawal', -amt, 'Pending', wid::text);
  return wid;
end $$;

-- Admin helpers. Normally called by the admin bot's Success/Reject buttons (api/bot.js); can also be run by hand.
create or replace function complete_withdrawal(wid bigint, hash text) returns void language plpgsql as $$
begin
  update withdrawals set status='Completed', tx_hash=hash, updated_at=now() where id=wid and status='Pending';
  if not found then raise exception 'NOT_PENDING'; end if;
  update transactions set status='Completed' where type='withdrawal' and note=wid::text;
end $$;
create or replace function fail_withdrawal(wid bigint) returns void language plpgsql as $$
declare w withdrawals;
begin
  select * into w from withdrawals where id=wid and status='Pending' for update;
  if not found then raise exception 'NOT_PENDING'; end if;
  update withdrawals set status='Rejected', updated_at=now() where id=wid;
  update profiles set app_balance = app_balance + w.amount where id=w.user_id;
  update transactions set status='Failed' where type='withdrawal' and note=wid::text;
end $$;

create or replace function app_state(uid uuid) returns jsonb language plpgsql stable as $$
declare p profiles;
begin
  select * into p from profiles where id = uid;
  if not found then raise exception 'NO_USER'; end if;
  return jsonb_build_object(
    'profile', jsonb_build_object('telegram_id', p.telegram_id, 'app_balance', p.app_balance, 'onchain_balance', p.onchain_balance,
      'wallet', p.wallet_address, 'mining_since', p.mining_since, 'mining_pending', p.mining_pending,
      'level', level_of(p.onchain_balance), 'rate_day', (select daily from levels where level = level_of(p.onchain_balance)),
      'unclaimed', unclaimed(p), 'checkin_done', coalesce(p.last_checkin = (now() at time zone 'utc')::date, false)),
    'config', (select jsonb_object_agg(key, value) from config),
    'tasks', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'reward', t.reward, 'icon', t.icon, 'url', t.url,
        'done', exists(select 1 from user_tasks u where u.user_id = uid and u.task_id = t.id)) order by t.sort), '[]'::jsonb) from tasks t where t.active),
    'crew', (select coalesce(jsonb_agg(m order by m.joined desc), '[]'::jsonb) from (
        select coalesce(nullif(c.username,''), c.first_name, 'Member') as name, c.created_at::date as joined,
          exists(select 1 from transactions x where x.user_id = c.id and x.type = 'mining' and x.created_at > now() - interval '7 days') as active,
          coalesce((select sum(amount) from transactions where user_id = uid and type = 'referral' and ref_user = c.id), 0) as earned
        from profiles c where c.referred_by = uid limit 100) m),
    'activity', (select coalesce(jsonb_agg(a), '[]'::jsonb) from (
        select case type when 'mining' then 'Mining reward' when 'checkin' then 'Daily check-in' when 'task' then 'Task reward'
          when 'referral' then 'Referral bonus' when 'withdrawal' then 'Withdrawal' else initcap(type) end as title, amount, status, created_at as at
        from transactions where user_id = uid order by id desc limit 20) a),
    'withdrawals', (select coalesce(jsonb_agg(w), '[]'::jsonb) from (select amount, status, created_at as at from withdrawals where user_id = uid order by id desc limit 10) w));
end $$;

-- Lock everything down (service_role bypasses RLS and keeps access).
alter table config enable row level security; alter table levels enable row level security; alter table profiles enable row level security;
alter table tasks enable row level security; alter table user_tasks enable row level security;
alter table transactions enable row level security; alter table withdrawals enable row level security;
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all functions in schema public from public, anon, authenticated;
