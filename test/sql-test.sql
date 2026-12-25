\set ON_ERROR_STOP on
create role anon; create role authenticated; create role service_role; -- stand-ins for Supabase roles
\i supabase/schema.sql
\i supabase/seed_levels.sql
update tasks set active = true where id in ('join_channel','follow_x');
do $$
declare a uuid; b uuid; x numeric; s jsonb; ok boolean; wid bigint;
begin
  assert level_of(0)=1 and level_of(231)=1 and level_of(232)=2 and level_of(29144)=10 and level_of(65445)=13 and level_of(65446)=14, 'level_of';
  assert (select daily from levels where level=1)=1200 and (select count(*) from levels)=300, 'levels seed';
  a := upsert_user(1,'alice','A',null); b := upsert_user(2,'bob','B',1);
  assert (select referred_by from profiles where id=b)=a, 'referral link';
  assert upsert_user(3,'self','S',3) is not null and (select referred_by from profiles where telegram_id=3) is null, 'no self-referral';
  update profiles set mining_since = now() - interval '3 hours' where id=b;
  select unclaimed(p) into x from profiles p where p.id=b; assert abs(x-150)<0.01, 'unclaimed 3h at 50/h got '||x;
  update profiles set mining_since = now() - interval '30 hours' where id=b;
  select unclaimed(p) into x from profiles p where p.id=b; assert abs(x-400)<0.01, 'cap 8h got '||x;
  x := claim_mining(b); assert abs(x-400)<0.01 and (select app_balance from profiles where id=b)=400, 'claim';
  assert (select app_balance from profiles where id=a)=40, 'referral 10%';
  ok:=false; begin perform claim_mining(b); exception when others then ok := sqlerrm='NOTHING_TO_CLAIM'; end; assert ok, 'double claim blocked';
  assert claim_checkin(b)=50; ok:=false; begin perform claim_checkin(b); exception when others then ok := sqlerrm='ALREADY_CLAIMED'; end; assert ok, 'checkin once/day';
  assert claim_task(b,'join_channel')=250; ok:=false; begin perform claim_task(b,'join_channel'); exception when others then ok := sqlerrm='ALREADY_CLAIMED'; end; assert ok, 'task once';
  ok:=false; begin perform claim_task(b,'join_group'); exception when others then ok := sqlerrm='NO_TASK'; end; assert ok, 'inactive task';
  -- wallet: bank pending at OLD rate, then new level applies
  update profiles set mining_since = now() - interval '2 hours' where id=b;
  perform set_wallet(b,'0:aa',29144);
  assert (select mining_pending from profiles where id=b)=100, 'pending banked at old rate';
  assert (select level_of(onchain_balance) from profiles where id=b)=10, 'level 10';
  ok:=false; begin perform set_wallet(a,'0:aa',1); exception when others then ok := sqlerrm='WALLET_IN_USE'; end; assert ok, 'wallet unique';
  -- withdrawals: wallet, min 10000, one pending, balance, holding >= 25% of amount, deduct at once, refund on reject
  update profiles set app_balance = 50000 where id=b;
  ok:=false; begin perform request_withdrawal(a,10000); exception when others then ok := sqlerrm='WALLET_REQUIRED'; end; assert ok, 'needs wallet';
  ok:=false; begin perform request_withdrawal(b,9999); exception when others then ok := sqlerrm='BELOW_MINIMUM'; end; assert ok, 'min';
  ok:=false; begin perform request_withdrawal(b,99999); exception when others then ok := sqlerrm='INSUFFICIENT_BALANCE'; end; assert ok, 'balance';
  perform set_onchain(b,2499);
  ok:=false; begin perform request_withdrawal(b,10000); exception when others then ok := sqlerrm='HOLDING_TOO_LOW'; end; assert ok, 'holding 2499 < 25% of 10000';
  perform set_onchain(b,2500); wid := request_withdrawal(b,10000);
  assert (select app_balance from profiles where id=b)=40000, 'deducted at once';
  ok:=false; begin perform request_withdrawal(b,10000); exception when others then ok := sqlerrm='PENDING_EXISTS'; end; assert ok, 'one pending at a time';
  perform fail_withdrawal(wid); assert (select app_balance from profiles where id=b)=50000 and (select status from withdrawals where id=wid)='Rejected', 'refunded on reject';
  ok:=false; begin perform fail_withdrawal(wid); exception when others then ok := sqlerrm='NOT_PENDING'; end; assert ok, 'no double refund';
  wid := request_withdrawal(b,10000); perform complete_withdrawal(wid,null);
  assert (select status from withdrawals where id=wid)='Completed' and (select status from transactions where note=wid::text)='Completed' and (select app_balance from profiles where id=b)=40000, 'completed keeps deduction';
  ok:=false; begin perform complete_withdrawal(wid,null); exception when others then ok := sqlerrm='NOT_PENDING'; end; assert ok, 'no double complete';
  perform set_onchain(b,29144);
  s := app_state(b);
  assert s->'profile'->>'level'='10' and (s->'profile'->>'checkin_done')::boolean and jsonb_array_length(s->'tasks')=2 and jsonb_array_length(s->'activity')>=5, 'state '||s::text;
  assert jsonb_array_length(app_state(a)->'crew')=1 and (app_state(a)->'crew'->0->>'earned')::numeric=40, 'crew';
  raise notice 'ALL SQL TESTS PASSED';
end $$;
-- anon must see nothing
set role anon; do $$ begin perform 1 from profiles; raise exception 'anon could read'; exception when insufficient_privilege then raise notice 'anon blocked OK'; end $$;
