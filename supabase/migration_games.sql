-- Games (Plinko, Mines). Run after the other migrations.
create table if not exists game_rounds(id bigserial primary key, user_id uuid not null references profiles(id), game text not null, bet numeric not null,
  status text not null default 'open', payout numeric not null default 0, seed text not null, state jsonb not null default '{}', created_at timestamptz default now());
create index if not exists game_rounds_open on game_rounds(user_id, game) where status = 'open';
alter table game_rounds enable row level security; revoke all on game_rounds from anon, authenticated;

create or replace function game_start(uid uuid, g text, amt numeric, sd text, st jsonb) returns bigint language plpgsql as $$
declare p profiles; rid bigint;
begin
  select * into p from profiles where id = uid for update;
  if amt <= 0 then raise exception 'BAD_BET'; end if;
  if exists(select 1 from game_rounds where user_id = uid and game = g and status = 'open') then raise exception 'ROUND_OPEN'; end if;
  if p.app_balance < amt then raise exception 'INSUFFICIENT_BALANCE'; end if;
  update profiles set app_balance = app_balance - amt where id = uid;
  insert into game_rounds(user_id, game, bet, seed, state) values (uid, g, amt, sd, st) returning id into rid;
  insert into transactions(user_id, type, amount) values (uid, 'game', -amt);
  return rid;
end $$;

create or replace function game_settle(rid bigint, uid uuid, pay numeric, stat text, st jsonb) returns void language plpgsql as $$
declare r game_rounds;
begin
  select * into r from game_rounds where id = rid and user_id = uid and status = 'open' for update;
  if not found then raise exception 'NO_ROUND'; end if;
  update game_rounds set status = stat, payout = pay, state = st where id = rid;
  if pay > 0 then
    update profiles set app_balance = app_balance + pay where id = uid;
    insert into transactions(user_id, type, amount) values (uid, 'game', pay);
  end if;
end $$;

create or replace function game_instant(uid uuid, g text, amt numeric, pay numeric, sd text, st jsonb) returns void language plpgsql as $$
declare p profiles;
begin
  select * into p from profiles where id = uid for update;
  if amt <= 0 then raise exception 'BAD_BET'; end if;
  if p.app_balance < amt then raise exception 'INSUFFICIENT_BALANCE'; end if;
  update profiles set app_balance = app_balance - amt + pay where id = uid;
  insert into game_rounds(user_id, game, bet, status, payout, seed, state) values (uid, g, amt, case when pay > amt then 'won' else 'lost' end, pay, sd, st);
  insert into transactions(user_id, type, amount) values (uid, 'game', pay - amt);
end $$;
revoke all on function game_start(uuid,text,numeric,text,jsonb), game_settle(bigint,uuid,numeric,text,jsonb), game_instant(uuid,text,numeric,numeric,text,jsonb) from public, anon, authenticated;
