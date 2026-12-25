-- PUNCH Miner economy. Run LAST (after all the other migrations).
insert into config values ('max_mining_hours',24),('ref_percent',10),('min_withdraw',10),('withdraw_hold_pct',0),('free_speed',0.5)
  on conflict (key) do update set value = excluded.value;
alter table profiles add column if not exists checkin_streak int not null default 0;
alter table profiles add column if not exists mining_notified_at timestamptz;
create table if not exists miners(id text primary key, name text not null, price numeric not null, speed numeric not null, sort int);
insert into miners values ('jab','Jab Box',1.5,0.5,1),('hook','Hook Rig',3,1.25,2),('cross','Cross Core',5,2.5,3),('upper','Uppercut Unit',7.5,3.75,4),('ko','Knockout Rack',10,5,5),('champ','Champion Vault',20,11,6)
  on conflict (id) do update set name=excluded.name, price=excluded.price, speed=excluded.speed, sort=excluded.sort;
create table if not exists user_miners(user_id uuid references profiles(id), miner text references miners(id), qty int not null default 0, primary key(user_id, miner));
create table if not exists miner_orders(id uuid primary key default gen_random_uuid(), user_id uuid not null references profiles(id), miner text not null references miners(id), status text not null default 'new', tx_hash text unique, created_at timestamptz default now());
alter table miners enable row level security; alter table user_miners enable row level security; alter table miner_orders enable row level security;
revoke all on miners, user_miners, miner_orders from anon, authenticated;

create or replace function speed_day(uid uuid) returns numeric language sql stable as $$
  select cfg('free_speed') + coalesce((select sum(um.qty * m.speed) from user_miners um join miners m on m.id = um.miner where um.user_id = uid), 0) $$;
create or replace function unclaimed(p profiles) returns numeric language sql stable as $$
  select case when p.mining_paid_at is null then 0 when p.wallet_address is null then p.mining_pending
    else least(p.mining_pending + extract(epoch from now() - p.mining_since) / 86400 * speed_day(p.id),
               greatest(p.mining_pending, cfg('max_mining_hours') / 24 * speed_day(p.id))) end $$;

create or replace function claim_mining(uid uuid) returns numeric language plpgsql as $$
declare p profiles; amt numeric; bonus numeric;
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  amt := round(unclaimed(p), 6);
  if amt <= 0 then raise exception 'NOTHING_TO_CLAIM'; end if;
  update profiles set app_balance = app_balance + amt, mining_pending = 0, mining_since = now(), mining_notified_at = null where id = uid;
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
create or replace function confirm_fee(uid uuid, hash text) returns void language plpgsql as $$
declare p profiles;
begin
  select * into p from profiles where id = uid for update;
  if p.mining_paid_at is not null then return; end if;
  insert into fee_payments(tx_hash, user_id) values (hash, uid);
  update profiles set mining_paid_at = now(), mining_pending = 0, mining_since = now() where id = uid;
end $$;
-- A bought miner is added after banking what the old speed already mined.
create or replace function confirm_order(oid uuid, hash text) returns void language plpgsql as $$
declare o miner_orders; p profiles;
begin
  select * into o from miner_orders where id = oid for update;
  if not found or o.status = 'paid' then return; end if;
  select * into p from profiles where id = o.user_id for update;
  update profiles set mining_pending = unclaimed(p), mining_since = now() where id = p.id;
  insert into user_miners values (o.user_id, o.miner, 1) on conflict (user_id, miner) do update set qty = user_miners.qty + 1;
  update miner_orders set status = 'paid', tx_hash = hash where id = oid;
end $$;
create or replace function claim_checkin(uid uuid) returns numeric language plpgsql as $$
declare p profiles; today date := (now() at time zone 'utc')::date; s int; amt numeric; rw numeric[] := array[0.2,0.3,0.4,0.5,0.6,0.7,0.99];
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  if p.last_checkin = today then raise exception 'ALREADY_CLAIMED'; end if;
  s := case when p.last_checkin = today - 1 then (p.checkin_streak % 7) + 1 else 1 end; amt := rw[s];
  update profiles set last_checkin = today, checkin_streak = s, app_balance = app_balance + amt where id = uid;
  insert into transactions(user_id, type, amount) values (uid, 'checkin', amt);
  return amt;
end $$;
create or replace function claim_full_miners(lim int) returns table(telegram_id bigint) language sql as $$
  with c as (select id from profiles p where mining_paid_at is not null and wallet_address is not null and mining_notified_at is null
               and unclaimed(p) >= cfg('max_mining_hours') / 24 * speed_day(p.id) * 0.9999 order by mining_since limit lim for update skip locked)
  update profiles p set mining_notified_at = now() from c where p.id = c.id returning p.telegram_id $$;
create or replace function app_state_v3(uid uuid) returns jsonb language sql stable as $$
  select app_state_v2(uid) || jsonb_build_object(
    'checkin', (select jsonb_build_object('streak', checkin_streak, 'last', last_checkin, 'today', (now() at time zone 'utc')::date) from profiles where id = uid),
    'speed', speed_day(uid),
    'owned', (select coalesce(jsonb_object_agg(miner, qty), '{}'::jsonb) from user_miners where user_id = uid),
    'miners', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'price', price, 'speed', speed) order by sort), '[]'::jsonb) from miners)) $$;
revoke all on function confirm_fee(uuid, text), confirm_order(uuid, text), claim_full_miners(int), app_state_v3(uuid) from public, anon, authenticated;

-- Quests: the old tasks are switched off. Fill in your links, then set active = true.
update tasks set active = false;
insert into tasks(id,title,reward,icon,kind,target,url,active,sort) values
 ('join_channel','Join PUNCH channel',1,'tg','link',null,'https://t.me/YOUR_CHANNEL',false,1),
 ('join_group','Join PUNCH chat group',1,'crew','link',null,'https://t.me/YOUR_GROUP',false,2),
 ('join_partner','Join Partner community',1,'crew','link',null,'https://t.me/YOUR_PARTNER',false,3)
 on conflict (id) do update set title=excluded.title, reward=excluded.reward, kind=excluded.kind, target=excluded.target, url=excluded.url, active=false, sort=excluded.sort;
