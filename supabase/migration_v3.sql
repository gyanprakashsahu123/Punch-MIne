-- Run once, after migration_v2.sql. Mining unlock fee + 200 KRG referral reward.
alter table profiles add column if not exists mining_paid_at timestamptz;
create table if not exists fee_payments(tx_hash text primary key, user_id uuid unique not null references profiles(id), created_at timestamptz default now());
alter table fee_payments enable row level security;
revoke all on fee_payments from anon, authenticated;
insert into config values ('ref_reward',200) on conflict (key) do nothing;

create or replace function unclaimed(p profiles) returns numeric language sql stable as $$
  select case when p.mining_paid_at is null then 0 when p.wallet_address is null then p.mining_pending
    else least(p.mining_pending + extract(epoch from now() - p.mining_since)/3600 * rate_hr(p.onchain_balance),
      greatest(p.mining_pending, cfg('max_mining_hours') * rate_hr(p.onchain_balance))) end $$;

create or replace function claim_mining(uid uuid) returns numeric language plpgsql as $$
declare p profiles; amt numeric;
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  amt := round(unclaimed(p), 6);
  if amt <= 0 then raise exception 'NOTHING_TO_CLAIM'; end if;
  update profiles set app_balance = app_balance + amt, mining_pending = 0, mining_since = now() where id = uid;
  insert into transactions(user_id, type, amount) values (uid, 'mining', amt);
  return amt;
end $$;

create or replace function confirm_fee(uid uuid, hash text) returns void language plpgsql as $$
declare p profiles;
begin
  select * into p from profiles where id = uid for update;
  if p.mining_paid_at is not null then return; end if;
  insert into fee_payments(tx_hash, user_id) values (hash, uid);
  update profiles set mining_paid_at = now(), mining_pending = 0, mining_since = now() where id = uid;
  if p.referred_by is not null then
    update profiles set app_balance = app_balance + cfg('ref_reward') where id = p.referred_by;
    insert into transactions(user_id, type, amount, ref_user) values (p.referred_by, 'referral', cfg('ref_reward'), uid);
  end if;
end $$;

create or replace function app_state_v2(uid uuid) returns jsonb language sql stable as $$
  select app_state(uid) || jsonb_build_object(
    'paid', (select mining_paid_at is not null from profiles where id = uid),
    'crew', (select coalesce(jsonb_agg(jsonb_build_object('name', coalesce(nullif(c.username,''), c.first_name, 'Member'),
        'joined', c.created_at::date, 'verified', c.mining_paid_at is not null,
        'earned', coalesce((select sum(amount) from transactions where user_id = uid and type = 'referral' and ref_user = c.id), 0))
        order by c.created_at desc), '[]'::jsonb)
      from (select * from profiles where referred_by = uid order by created_at desc limit 100) c)) $$;

revoke all on function confirm_fee(uuid, text), app_state_v2(uuid) from public, anon, authenticated;
