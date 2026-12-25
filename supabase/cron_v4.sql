-- Replace YOUR-APP and YOUR_CRON_SECRET, then run once.
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('cixc-withdraw-check', '* * * * *', $$
  select net.http_post(url := 'https://YOUR-APP.vercel.app/api/cron',
    headers := '{"Content-Type":"application/json","x-cron-secret":"YOUR_CRON_SECRET"}'::jsonb, body := '{}'::jsonb)
$$);
