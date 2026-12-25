-- Run after migration_games.sql. 7-day check-in streak (10,20,30,40,50,60,100) and its state.
alter table profiles add column if not exists checkin_streak int not null default 0;
create or replace function claim_checkin(uid uuid) returns numeric language plpgsql as $$
declare p profiles; today date := (now() at time zone 'utc')::date; s int; amt numeric; rw numeric[] := array[10,20,30,40,50,60,100];
begin
  select * into p from profiles where id = uid for update;
  if not found then raise exception 'NO_USER'; end if;
  if p.last_checkin = today then raise exception 'ALREADY_CLAIMED'; end if;
  s := case when p.last_checkin = today - 1 then (p.checkin_streak % 7) + 1 else 1 end; amt := rw[s];
  update profiles set last_checkin = today, checkin_streak = s, app_balance = app_balance + amt where id = uid;
  insert into transactions(user_id, type, amount) values (uid, 'checkin', amt);
  return amt;
end $$;
create or replace function app_state_v3(uid uuid) returns jsonb language sql stable as $$
  select app_state_v2(uid) || jsonb_build_object('checkin', (select jsonb_build_object('streak', checkin_streak, 'last', last_checkin, 'today', (now() at time zone 'utc')::date) from profiles where id = uid)) $$;
revoke all on function app_state_v3(uuid) from public, anon, authenticated;
