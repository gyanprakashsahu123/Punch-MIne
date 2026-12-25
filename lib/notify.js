/* Messages the bot sends to users. A user who blocked the bot is skipped silently. */
const { db, tg } = require('./core');
const appBtn = () => process.env.APP_DOMAIN ? { inline_keyboard: [[{ text: '🥊 Open PUNCH', web_app: { url: 'https://' + process.env.APP_DOMAIN } }]] } : undefined;
const toTelegram = async (chat, text) => { try { await tg('sendMessage', { chat_id: chat, text, reply_markup: appBtn() }); return true; } catch (e) { return false; } };
const toUser = async (uid, text) => { try { const { data } = await db().from('profiles').select('telegram_id').eq('id', uid).single(); return data ? await toTelegram(data.telegram_id, text) : false; } catch (e) { return false; } };
const WELCOME = 'Welcome to PUNCH Miner 🥊\n\nMine PUNCH right inside Telegram: verify your TON wallet, upgrade your servers, claim your rewards, complete quests and invite friends.\n\nTap the button below to open the app.';
async function welcome(chat) {
  if (process.env.APP_DOMAIN) { try { await tg('sendPhoto', { chat_id: chat, photo: `https://${process.env.APP_DOMAIN}/assets/punch-logo.webp`, caption: WELCOME, reply_markup: appBtn() }); return; } catch (e) { /* fall back to text */ } }
  await toTelegram(chat, WELCOME);
}
module.exports = { toTelegram, toUser, welcome };
