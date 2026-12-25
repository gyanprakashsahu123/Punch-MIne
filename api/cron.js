// Called every minute by Supabase: finishes old withdrawal checks and tells users when their mining is full.
const { db, env, rpc } = require('../lib/core');
const { finishCheck } = require('../lib/withdrawals');
const { toTelegram } = require('../lib/notify');
module.exports = async (req, res) => {
  try {
    if (req.headers['x-cron-secret'] !== env('CRON_SECRET')) return res.status(401).end();
    const { data, error } = await db().from('withdrawals').select('id').eq('status', 'Checking').lte('check_after', new Date().toISOString()).order('check_after').limit(5);
    if (error) throw new Error(error.message);
    for (const w of data) await finishCheck(w.id).catch(e => console.error('check', w.id, e.message));
    const full = await rpc('claim_full_miners', { lim: 25 }); // marks them as notified, so each user is told once per full cycle
    for (const m of full || []) await toTelegram(m.telegram_id, '⛏ Your mining is full! Claim your PUNCH now so your miner can start again.');
    res.status(200).json({ ok: true });
  } catch (e) { console.error(e); res.status(500).end(); }
};
