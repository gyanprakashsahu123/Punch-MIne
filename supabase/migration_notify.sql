-- Run once. Lets the bot tell users when their mining is full.
alter table profiles add column if not exists mining_notified_at timestamptz;

-- Users who are already full right now are marked, so nobody gets a flood of messages on day one.
update profiles p set mining_notified_at = now()
 where mining_paid_at is not null and wallet_address is not null and unclaimed(p) >= cfg('max_mining_hours') * rate_hr(p.onchain_balance) * 0.9999;

-- A claim starts a new cycle, so the next "full" message can be sent again.
create or replace function claim_amt(uid uuid, amt numeric, bal numeric) returns numeric language plpgsql as $$
declare p profiles; bonus numeric;
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  if p.mining_paid_at is null then raise exception 'NOTHING_TO_CLAIM'; end if;
  amt := round(amt, 6);
  if amt <= 0 then raise exception 'NOTHING_TO_CLAIM'; end if;
  update profiles set app_balance = app_balance + amt, mining_pending = 0, mining_since = now(), onchain_balance = bal, onchain_checked_at = now(), mining_notified_at = null where id = uid;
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
revoke all on function claim_amt(uuid, numeric, numeric) from public, anon, authenticated;

-- Picks users whose mining is full and not yet notified, marks them, and returns who to message.
create or replace function claim_full_miners(lim int) returns table(telegram_id bigint) language sql as $$
  with c as (select id from profiles p where mining_paid_at is not null and wallet_address is not null and mining_notified_at is null
               and unclaimed(p) >= cfg('max_mining_hours') * rate_hr(p.onchain_balance) * 0.9999
             order by mining_since limit lim for update skip locked)
  update profiles p set mining_notified_at = now() from c where p.id = c.id returning p.telegram_id $$;
revoke all on function claim_full_miners(int) from public, anon, authenticated;
