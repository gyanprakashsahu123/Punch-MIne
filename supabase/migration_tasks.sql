-- Run once. Adds the automatic task types and the 8 new tasks.
alter table tasks drop constraint if exists tasks_kind_check;
alter table tasks add constraint tasks_kind_check check (kind in ('telegram','link','wallet','name','refs','level'));
insert into tasks(id,title,reward,icon,kind,target,url,active,sort) values
 ('verify_wallet','Complete Wallet Verification',150,'wallet','wallet',null,null,true,10),
 ('name_krag','Add "$KRAG" to Telegram Name',100,'tg','name','$KRAG',null,true,11),
 ('invite_1','Invite 1 Verified Friend',100,'crew','refs','1',null,true,12),
 ('invite_3','Invite 3 Verified Friends',300,'crew','refs','3',null,true,13),
 ('lvl_2','Reach Lv.2',200,'levels','level','2',null,true,14),
 ('lvl_3','Reach Lv.3',200,'levels','level','3',null,true,15),
 ('lvl_4','Reach Lv.4',200,'levels','level','4',null,true,16),
 ('lvl_5','Reach Lv.5',200,'levels','level','5',null,true,17)
on conflict (id) do update set title=excluded.title, reward=excluded.reward, icon=excluded.icon, kind=excluded.kind, target=excluded.target, url=excluded.url, active=true, sort=excluded.sort;
