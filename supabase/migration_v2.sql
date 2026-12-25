-- Run once in Supabase > SQL Editor (after schema.sql and seed_levels.sql).
-- 1) A level drop or wallet disconnect no longer cuts already mined coins.
create or replace function unclaimed(p profiles) returns numeric language sql stable as $$
  select least(p.mining_pending + extract(epoch from now() - p.mining_since)/3600 * rate_hr(p.onchain_balance),
               greatest(p.mining_pending, cfg('max_mining_hours') * rate_hr(p.onchain_balance))) $$;

-- 2) Join tasks, 200 KRG each. The bot must be admin in all three chats.
insert into tasks(id,title,reward,icon,kind,target,url,active,sort) values
 ('join_group','Join KRAG support group',200,'crew','telegram','@krag_group','https://t.me/krag_group',true,1),
 ('join_channel','Join KRAG news channel',200,'tg','telegram','@krag_news','https://t.me/krag_news',true,2),
 ('join_payout','Join KRAG payout channel',200,'wallet','telegram','@krag_withdrawals','https://t.me/krag_withdrawals',true,3)
on conflict (id) do update set title=excluded.title, reward=excluded.reward, icon=excluded.icon,
  kind=excluded.kind, target=excluded.target, url=excluded.url, active=true, sort=excluded.sort;
