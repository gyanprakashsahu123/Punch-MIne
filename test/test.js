process.env.APP_JWT_SECRET = 'test-secret'; process.env.BOT_TOKEN = '123:ABC';
const assert = require('assert'), crypto = require('crypto'), nacl = require('tweetnacl');
const { Address, beginCell, storeStateInit } = require('@ton/core');
const core = require('../lib/core'), { verifyProof } = require('../lib/ton');
const hm = (k, s) => crypto.createHmac('sha256', k).update(s);

// Telegram initData
function mkInit(user, age = 0, token = process.env.BOT_TOKEN, extra = {}) {
  const p = { auth_date: String(Math.floor(Date.now() / 1e3) - age), query_id: 'q1', user: JSON.stringify(user), ...extra };
  const str = Object.keys(p).sort().map(k => k + '=' + p[k]).join('\n');
  p.hash = hm(hm('WebAppData', token).digest(), str).digest('hex'); return new URLSearchParams(p).toString();
}
const u = { id: 42, first_name: 'Ann', username: 'ann' };
assert.equal(core.checkInitData(mkInit(u), '123:ABC').user.id, 42);
assert.equal(core.checkInitData(mkInit(u, 0, 'other:token'), '123:ABC'), null, 'wrong bot token');
assert.equal(core.checkInitData(mkInit(u, 90000), '123:ABC'), null, 'expired');
assert.equal(core.checkInitData(mkInit(u).replace('Ann', 'Eve'), '123:ABC'), null, 'tampered');
assert.equal(core.checkInitData(mkInit(u, 0, '123:ABC', { start_param: 'ref_7' }), '123:ABC').start_param, 'ref_7');

// JWT
const t = core.signJwt('user-1'); assert.equal(core.verifyJwt(t).sub, 'user-1');
assert.equal(core.verifyJwt(t.slice(0, -2) + 'xx'), null); assert.equal(core.verifyJwt(core.signJwt('u', -5)), null); assert.equal(core.verifyJwt(''), null);

// wallet payload is bound to the user
const pl = core.makePayload('u1'); assert(core.checkPayload('u1', pl)); assert(!core.checkPayload('u2', pl)); assert(!core.checkPayload('u1', pl + 'x'));

// TON proof (synthetic wallet v4-style and v5-style stateInit)
function wallet(off) {
  const kp = nacl.sign.keyPair(), pub = Buffer.from(kp.publicKey);
  const b = beginCell(); off === 65 ? b.storeBit(1).storeUint(1, 32).storeUint(2147483409, 32) : b.storeUint(1, 32).storeUint(698983191, 32);
  const data = b.storeBuffer(pub).storeBit(0).endCell(), code = beginCell().storeUint(0xabcd, 16).endCell();
  const si = beginCell().store(storeStateInit({ code, data })).endCell();
  return { kp, pub, si, addr: new Address(0, si.hash()) };
}
function proof(w, { domain = 'app.example.com', payload = 'abc.123.def', ts = Math.floor(Date.now() / 1e3), key = w.kp } = {}) {
  const sha = b => crypto.createHash('sha256').update(b).digest();
  const wc = Buffer.alloc(4); wc.writeInt32BE(0); const tb = Buffer.alloc(8); tb.writeBigUInt64LE(BigInt(ts)); const dl = Buffer.alloc(4); dl.writeUInt32LE(domain.length);
  const msg = Buffer.concat([Buffer.from('ton-proof-item-v2/'), wc, w.addr.hash, dl, Buffer.from(domain), tb, Buffer.from(payload)]);
  const sig = nacl.sign.detached(sha(Buffer.concat([Buffer.from([0xff, 0xff]), Buffer.from('ton-connect'), sha(msg)])), key.secretKey);
  return { account: { address: w.addr.toRawString(), publicKey: w.pub.toString('hex'), walletStateInit: w.si.toBoc().toString('base64') },
    proof: { timestamp: ts, domain: { lengthBytes: domain.length, value: domain }, payload, signature: Buffer.from(sig).toString('base64') } };
}
for (const off of [64, 65]) {
  const w = wallet(off), ok = proof(w);
  assert.equal(verifyProof(ok, 'app.example.com'), w.addr.toRawString(), 'valid v' + off);
  assert.equal(verifyProof(proof(w, { domain: 'evil.com' }), 'app.example.com'), null, 'domain mismatch');
  assert.equal(verifyProof(proof(w, { ts: 1000 }), 'app.example.com'), null, 'old timestamp');
  assert.equal(verifyProof(proof(w, { key: nacl.sign.keyPair() }), 'app.example.com'), null, 'wrong signer');
  const bad = JSON.parse(JSON.stringify(ok)); bad.proof.payload = 'other.1.2'; assert.equal(verifyProof(bad, 'app.example.com'), null, 'payload swap');
  const whale = wallet(64), steal = proof(w); steal.account.address = whale.addr.toRawString(); assert.equal(verifyProof(steal, 'app.example.com'), null, 'claiming someone else address');
}
const { proofOrThrow } = require('../lib/ton'), why = (p, d = 'app.example.com') => { try { proofOrThrow(p, d); return 'ok'; } catch (e) { return e.message; } };
{ const w = wallet(64); assert.equal(why(proof(w)), 'ok'); assert.equal(why(proof(w), 'other.com'), 'PROOF_DOMAIN_MISMATCH'); assert.equal(why(proof(w, { ts: 5 })), 'PROOF_STALE');
  assert.equal(why(proof(w, { key: nacl.sign.keyPair() })), 'PROOF_BAD_SIGNATURE'); const x = proof(w); x.account.address = wallet(64).addr.toRawString(); assert.equal(why(x), 'PROOF_ADDRESS_MISMATCH'); assert.equal(why({ account: {}, proof: {} }), 'PROOF_BAD_FORMAT'); }
console.log('ALL JS TESTS PASSED');
