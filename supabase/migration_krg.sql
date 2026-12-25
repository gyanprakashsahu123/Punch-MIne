-- Run last. KRG: 5% lifetime commission on claims of verified referrals; no flat bonus.
insert into config values ('ref_percent',5) on conflict (key) do update set value = 5;
create or replace function claim_mining(uid uuid) returns numeric language plpgsql as $$
declare p profiles; amt numeric; bonus numeric;
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  amt := round(unclaimed(p), 6);
  if amt <= 0 then raise exception 'NOTHING_TO_CLAIM'; end if;
  update profiles set app_balance = app_balance + amt, mining_pending = 0, mining_since = now() where id = uid;
  insert into transactions(user_id, type, amount) values (uid, 'mining', amt);
  if p.referred_by is not null and p.mining_paid_at is not null then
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
revoke all on function confirm_fee(uuid, text) from public, anon, authenticated;
