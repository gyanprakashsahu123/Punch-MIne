// Run once after deploying:  BOT_TOKEN=... TG_WEBHOOK_SECRET=... APP_URL=https://your-app.vercel.app node scripts/set-webhook.js
const { BOT_TOKEN, TG_WEBHOOK_SECRET, APP_URL } = process.env;
if (!BOT_TOKEN || !TG_WEBHOOK_SECRET || !APP_URL) { console.error('Set BOT_TOKEN, TG_WEBHOOK_SECRET, APP_URL'); process.exit(1); }
fetch(`https://api.telegram.org/bot${BOT_TOKEN}/setWebhook`, { method: 'POST', headers: { 'content-type': 'application/json' },
  body: JSON.stringify({ url: APP_URL.replace(/\/$/, '') + '/api/bot', secret_token: TG_WEBHOOK_SECRET, allowed_updates: ['callback_query', 'message'] }) }).then(r => r.json()).then(console.log);
