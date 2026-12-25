-- Run once, after migration_v3.sql. Two-step withdrawals.
alter table withdrawals add column if not exists check_after timestamptz, add column if not exists claimed_by bigint;

create or replace function request_withdrawal(uid uuid, amt numeric) returns bigint language plpgsql as $$
declare p profiles; wid bigint;
begin
  select * into p from profiles where id = uid for update;
  if p.wallet_address is null then raise exception 'WALLET_REQUIRED'; end if;
  if amt < cfg('min_withdraw') then raise exception 'BELOW_MINIMUM'; end if;
  if exists(select 1 from withdrawals where user_id = uid and status in ('Checking','Pending')) then raise exception 'PENDING_EXISTS'; end if;
  if p.app_balance < amt then raise exception 'INSUFFICIENT_BALANCE'; end if;
  if p.onchain_balance < amt * cfg('withdraw_hold_pct') / 100 then raise exception 'HOLDING_TOO_LOW'; end if;
  update profiles set app_balance = app_balance - amt where id = uid;
  insert into withdrawals(user_id, amount, address, status, check_after) values (uid, amt, p.wallet_address, 'Checking', now() + interval '60 seconds') returning id into wid;
  insert into transactions(user_id, type, amount, status, note) values (uid, 'withdrawal', -amt, 'Checking', wid::text);
  return wid;
end $$;

-- Second check after 60 s: pass -> Pending (true only for the first caller), fail -> refund.
create or replace function finish_check(wid bigint, passed boolean) returns boolean language plpgsql as $$
declare w withdrawals;
begin
  select * into w from withdrawals where id = wid and status = 'Checking' for update;
  if not found then return false; end if;
  update withdrawals set status = case when passed then 'Pending' else 'Cancelled' end, updated_at = now() where id = wid;
  update transactions set status = case when passed then 'Pending' else 'Failed' end where type = 'withdrawal' and note = wid::text;
  if not passed then update profiles set app_balance = app_balance + w.amount where id = w.user_id; end if;
  return true;
end $$;

-- 'pay' locks to one admin; 'ok' needs that lock; 'no' is refused if someone else holds it.
create or replace function admin_withdrawal(wid bigint, admin bigint, act text) returns void language plpgsql as $$
declare w withdrawals;
begin
  select * into w from withdrawals where id = wid and status = 'Pending' for update;
  if not found then raise exception 'NOT_PENDING'; end if;
  if w.claimed_by is not null and w.claimed_by <> admin then raise exception 'CLAIMED_BY_OTHER'; end if;
  if act = 'pay' then
    if w.claimed_by = admin then raise exception 'ALREADY_YOURS'; end if;
    update withdrawals set claimed_by = admin where id = wid;
  elsif act = 'ok' then
    if w.claimed_by is null then raise exception 'CLAIM_FIRST'; end if;
    perform complete_withdrawal(wid, null);
  else perform fail_withdrawal(wid);
  end if;
end $$;

revoke all on function finish_check(bigint, boolean), admin_withdrawal(bigint, bigint, text) from public, anon, authenticated;
