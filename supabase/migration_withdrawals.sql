-- Only needed if you already ran an older schema.sql
insert into config values ('min_withdraw',10000),('withdraw_hold_pct',25) on conflict (key) do update set value=excluded.value;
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

create or replace function fail_withdrawal(wid bigint) returns void language plpgsql as $$
declare w withdrawals;
begin
  select * into w from withdrawals where id=wid and status='Pending' for update;
  if not found then raise exception 'NOT_PENDING'; end if;
  update withdrawals set status='Rejected', updated_at=now() where id=wid;
  update profiles set app_balance = app_balance + w.amount where id=w.user_id;
  update transactions set status='Failed' where type='withdrawal' and note=wid::text;
end $$;
revoke all on all functions in schema public from public, anon, authenticated;
