-- Run once. Withdrawals skip the 60 s wait: holding is checked at submit, then the request goes straight to the admin group.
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
  insert into withdrawals(user_id, amount, address, status) values (uid, amt, p.wallet_address, 'Pending') returning id into wid;
  insert into transactions(user_id, type, amount, status, note) values (uid, 'withdrawal', -amt, 'Pending', wid::text);
  return wid;
end $$;
