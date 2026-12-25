# KRAG — Telegram Mini App (Vercel + Supabase)

```
Telegram Mini App ──► Vercel (public/ static + api/ serverless) ──► Supabase Postgres
                              │  └─► TON Center (on-chain CXY balance)
                              └─► Telegram Bot API (task verification)
```
The browser never talks to Supabase. Only `api/*` does, with the **service_role key** kept in Vercel env vars.
All balances, levels, mining, check-ins, tasks, referrals and withdrawals are decided on the server (SQL functions, row-locked, atomic).

## Deploy
1. **Supabase**: create a project → SQL Editor → run `supabase/schema.sql`, then `supabase/seed_levels.sql`. (Already ran an older schema? Run `supabase/migration_withdrawals.sql` instead.)
2. **Telegram**: @BotFather → create the bot (copy the token). Get your own numeric Telegram ID (e.g. from @userinfobot) and press **Start** on your bot so it can message you.
3. **GitHub**: push this folder to a repo (`.env` is git-ignored).
4. **Vercel**: import the repo (Framework "Other"; `vercel.json` sets `public/` as output). Add every variable from `.env.example`. Deploy. Set `APP_DOMAIN` to the final host (e.g. `krag.vercel.app`) and redeploy.
5. **Admin webhook** (once, from your computer): `BOT_TOKEN=… TG_WEBHOOK_SECRET=… APP_URL=https://your-app.vercel.app npm run webhook`
6. Edit `public/tonconnect-manifest.json` with your real URL, commit, push. Point the bot's Mini App / menu button at the Vercel URL.
7. Tasks: in Supabase table `tasks`, replace the `YOUR_*` placeholders and set `active = true`. For `telegram` tasks the bot must be **admin** of that channel/group.

Local checks: `npm i && npm test && node test/api-test.js`; SQL: run `supabase/schema.sql`, `seed_levels.sql` and `test/sql-test.sql` on any Postgres.
Outside Telegram the app runs as an offline demo; inside Telegram it is fully server-backed. **Nothing is stored in Telegram CloudStorage.**

## Withdrawal flow
1. User taps Withdraw. The server re-reads their on-chain CXY balance, then checks (in one SQL transaction): verified wallet · amount ≥ **10,000 CXY** · no other pending request · enough app balance · **on-chain holding ≥ 25 % of the amount** (checked at submit time only). No fee.
2. The amount is **deducted immediately** and a *Pending* request is created. The user sees the status in the app only.
3. Your admin bot sends **you** (one admin, `ADMIN_TELEGRAM_ID`) a private message: username + ID, amount, wallet, on-chain holding and level, with **✅ Success / ❌ Reject** buttons. If that message cannot be delivered the request is cancelled and refunded automatically.
4. You send the CXY from your wallet to the shown address, then tap **Success** (status → Completed). **Reject** refunds the balance (status → Rejected, no reason). Buttons only work from the admin's chat, and only once per request.
Limits (`min_withdraw`, `withdraw_hold_pct`) are rows in table `config`.

## Market
Price and quotes come from STON.fi's public API through `api/market.js` (read-only). The "Execute on STON.fi" button opens STON.fi with the pair and amount pre-filled; swaps never run inside this app. 24 h change / volume are not shown (not requested from the API).

## Rules enforced by the server
- **Login**: Telegram `initData` HMAC-validated with the bot token (max 24 h old), then a 24 h session token.
- **Level and speed** come only from the verified on-chain balance (refreshed every 5 min and before each mining claim). App balance never counts.
- **Wallet ownership**: TON Connect `ton_proof` (wallets v3/v4/v5); one wallet per account.
- **Mining**: banked + elapsed × current-level rate, capped at `max_mining_hours` (8). Wallet changes bank pending mining at the old rate first.
- **Daily check-in**: one per UTC day, flat `checkin_reward` (50) for everyone.
- **Referrals**: `?startapp=ref_<telegram_id>`; referrer earns `ref_percent` (10 %) of each claim by the invitee.
- Levels live in table `levels` (`npm run gen:levels` regenerates them from the generator in `public/app.js`).

## Tested vs not tested
Tested here: schema + every SQL function on PostgreSQL 16 (caps, double-claim blocks, referral, wallet uniqueness, all withdrawal rules incl. 25 % holding, one pending, refund on reject, no double processing, anon access blocked); Telegram auth, JWT, ton_proof (synthetic v4/v5 wallets, tampering cases); the withdraw endpoint, admin-bot webhook (wrong secret, non-admin, idempotency) and market endpoint with Telegram/TON Center/STON.fi mocked; frontend live mode with a mocked API.
**Not tested (no network access to them from my environment):** real Supabase/Vercel deploy, STON.fi API (`api/market.js` — check the `swap/simulate` response and the TON asset address in their docs; override with `TON_ASSET` / `STONFI_API`), the `app.ston.fi/swap?ft=&tt=&fa=` link format, TON Center jetton lookup (`lib/ton.js → jettonBalance`; check the response against your CXY jetton and `JETTON_DECIMALS`), real wallet apps producing proofs, Telegram Bot API calls. Test these on a testnet/test bot first.

## Not implemented
In-app swaps (STON.fi does the swap), deposits (button says "coming soon"), automatic payouts (the admin pays manually; no hot wallet in the repo on purpose), admin dashboard, rate limiting (enable Vercel Firewall / add Upstash), anti-bot/multi-account detection beyond one-wallet-per-account, `link` tasks are honor-based. Level/holding/mining numbers are still demo tokenomics until you approve them.

## Before the CXY token exists (pre-launch mode)
Leave `JETTON_MASTER` empty in Vercel. Then: login, mining, check-in, tasks, referrals and wallet connect (ownership proof) all work; every wallet counts as 0 CXY, so everyone is level 1. Market shows "Not listed yet" and withdrawals are switched off. When the token is live, add `JETTON_MASTER` (and `JETTON_DECIMALS`) in Vercel and redeploy.
