import { createServer } from 'node:http';
import { createCipheriv, createDecipheriv, randomBytes, timingSafeEqual } from 'node:crypto';
import { mkdir, readFile, writeFile, unlink, readdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.dirname(fileURLToPath(import.meta.url));
const privateDir = path.resolve(process.env.PRIVATE_DATA_DIR ?? path.join(root, 'private'));
const recipientFile = path.join(privateDir, 'recipient.json');
const receiptsDir = path.join(privateDir, 'receipts');
const accountsDir = path.join(privateDir, 'accounts');
const withdrawalsDir = path.join(privateDir, 'withdrawals');
const maxReceiptBytes = 5 * 1024 * 1024;
const uploadCounts = new Map();
const webRoot = path.resolve(process.env.WEB_ROOT ?? path.join(root, '..', 'build', 'web'));
const port = Number(process.env.PORT ?? 8080);
const host = process.env.HOST ?? '0.0.0.0';
const adminPassword = process.env.ADMIN_PASSWORD ?? '';
const encryptionKey = Buffer.from(process.env.RECIPIENT_ENCRYPTION_KEY ?? '', 'hex');
const secureCookie = process.env.COOKIE_SECURE === 'true';
const sessions = new Map();
const loginFailures = new Map();
let referralCreditQueue = Promise.resolve();
const sessionMaxAgeMs = 8 * 60 * 60 * 1000;

if (adminPassword.length < 16) throw new Error('Set ADMIN_PASSWORD to a unique value of at least 16 characters.');
if (encryptionKey.length !== 32) throw new Error('Set RECIPIENT_ENCRYPTION_KEY to 64 hexadecimal characters.');
if (privateDir === webRoot || privateDir.startsWith(`${webRoot}${path.sep}`) || webRoot.startsWith(`${privateDir}${path.sep}`)) {
  throw new Error('PRIVATE_DATA_DIR and WEB_ROOT must be separate directories.');
}

function json(res, status, body) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    'Referrer-Policy': 'no-referrer',
  });
  res.end(JSON.stringify(body));
}

function originAllowed(req) {
  const origin = req.headers.origin;
  const normalize = value => {
    try { return new URL(value).origin; }
    catch { return null; }
  };
  const allowed = new Set();
  const addOrigin = value => {
    const normalized = normalize(value);
    if (normalized && normalized !== 'null') allowed.add(normalized);
  };
  addOrigin(process.env.APP_ORIGIN);

  // Render terminates TLS before forwarding to Node. Build candidate public
  // origins from proxy headers and Host, supporting comma-separated chains.
  const protos = String(req.headers['x-forwarded-proto'] ?? '')
    .split(',').map(value => value.trim()).filter(Boolean);
  if (protos.length === 0) protos.push(req.socket.encrypted ? 'https' : 'http');
  const hosts = [
    req.headers['x-forwarded-host'],
    req.headers['x-original-host'],
    req.headers.host,
  ].flatMap(value => String(value ?? '').split(',').map(part => part.trim()).filter(Boolean));
  for (const host of new Set(hosts)) {
    for (const proto of new Set(protos)) addOrigin(`${proto}://${host}`);
  }

  if (origin) {
    const normalized = normalize(origin);
    if (!normalized || normalized === 'null') return false;
    if (allowed.has(normalized)) return true;
    // Some reverse proxies report an internal host. In that case, only trust
    // browser-marked same-origin requests whose Referer agrees with Origin.
    return req.headers['sec-fetch-site'] === 'same-origin'
      && normalize(req.headers.referer) === normalized;
  }

  if (['GET', 'HEAD'].includes(req.method)) return true;
  return req.headers['sec-fetch-site'] === 'same-origin'
    && allowed.has(normalize(req.headers.referer));
}

function readBody(req, maxBytes = 16_384) {
  return new Promise((resolve, reject) => {
    let body = '';
    req.on('data', chunk => {
      body += chunk;
      if (body.length > maxBytes) {
        reject(new Error('Request body too large'));
        req.destroy();
      }
    });
    req.on('end', () => {
      try { resolve(body ? JSON.parse(body) : {}); }
      catch { reject(new Error('Invalid JSON')); }
    });
    req.on('error', reject);
  });
}

function cookieValue(req, key) {
  const cookie = req.headers.cookie ?? '';
  const item = cookie.split(';').map(v => v.trim()).find(v => v.startsWith(`${key}=`));
  return item ? decodeURIComponent(item.slice(key.length + 1)) : '';
}

function isAdmin(req) {
  const token = cookieValue(req, 'lp_admin');
  const expires = sessions.get(token);
  if (!expires) return false;
  if (expires < Date.now()) { sessions.delete(token); return false; }
  sessions.set(token, Date.now() + sessionMaxAgeMs);
  return true;
}

function equalSecret(candidate, expected) {
  const a = Buffer.from(candidate);
  const b = Buffer.from(expected);
  if (a.length !== b.length) {
    const padded = Buffer.alloc(b.length);
    a.copy(padded, 0, 0, Math.min(a.length, b.length));
    timingSafeEqual(padded, b);
    return false;
  }
  return timingSafeEqual(a, b);
}

async function loadRecipient() {
  try {
    const record = JSON.parse(await readFile(recipientFile, 'utf8'));
    const decipher = createDecipheriv('aes-256-gcm', encryptionKey, Buffer.from(record.iv, 'hex'));
    decipher.setAuthTag(Buffer.from(record.tag, 'hex'));
    const plaintext = Buffer.concat([decipher.update(Buffer.from(record.data, 'hex')), decipher.final()]).toString('utf8');
    try {
      const value = JSON.parse(plaintext);
      if (value && typeof value === 'object' && !Array.isArray(value)) {
        const accountNumber = String(value.accountNumber ?? '').replace(/\s/g, '');
        const accountName = String(value.accountName ?? 'Safe Haven').trim() || 'Safe Haven';
        if (/^\d{10}$/.test(accountNumber)) return { accountNumber, accountName };
      }
    } catch {}
    // Preserve recipient settings saved by older versions, which encrypted only the number.
    const accountNumber = plaintext.replace(/\s/g, '');
    return /^\d{10}$/.test(accountNumber) ? { accountNumber, accountName: 'Safe Haven' } : null;
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
}

async function saveRecipient(accountNumber, accountName) {
  await mkdir(privateDir, { recursive: true });
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', encryptionKey, iv);
  const encrypted = Buffer.concat([cipher.update(JSON.stringify({ accountNumber, accountName }), 'utf8'), cipher.final()]);
  await writeFile(recipientFile, JSON.stringify({ iv: iv.toString('hex'), tag: cipher.getAuthTag().toString('hex'), data: encrypted.toString('hex') }), { mode: 0o600 });
}

function accountPath(id) { return path.join(accountsDir, `${id}.json`); }
function withdrawalMetadataPath(id) { return path.join(withdrawalsDir, `${id}.json`); }
function sealText(value) {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', encryptionKey, iv);
  const encrypted = Buffer.concat([cipher.update(value, 'utf8'), cipher.final()]);
  return { iv: iv.toString('hex'), tag: cipher.getAuthTag().toString('hex'), data: encrypted.toString('hex') };
}
function openText(record) {
  const decipher = createDecipheriv('aes-256-gcm', encryptionKey, Buffer.from(record.iv, 'hex'));
  decipher.setAuthTag(Buffer.from(record.tag, 'hex'));
  return Buffer.concat([decipher.update(Buffer.from(record.data, 'hex')), decipher.final()]).toString('utf8');
}
async function readAccount(id) {
  if (!/^[a-f0-9]{64}$/.test(id)) return null;
  try { return JSON.parse(await readFile(accountPath(id), 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return null; throw error; }
}
async function listAccounts() {
  let files;
  try { files = await readdir(accountsDir); }
  catch (error) { if (error.code === 'ENOENT') return []; throw error; }
  return (await Promise.all(files.filter(file => /^[a-f0-9]{64}\.json$/.test(file)).map(async file => {
    try { return { id: file.slice(0, -5), ...JSON.parse(await readFile(path.join(accountsDir, file), 'utf8')) }; }
    catch { return null; }
  }))).filter(Boolean);
}
async function currentAccount(req, res, create = false) {
  const id = cookieValue(req, 'lp_user');
  let account = await readAccount(id);
  if (account || !create) return account ? { id, account } : null;
  await mkdir(accountsDir, { recursive: true, mode: 0o700 });
  const all = await listAccounts();
  const knownCodes = new Set(all.map(item => item.referralCode));
  let referralCode;
  do { referralCode = randomBytes(5).toString('hex').toUpperCase(); } while (knownCodes.has(referralCode));
  const newId = randomBytes(32).toString('hex');
  account = { referralCode, referrerCode: null, createdAt: new Date().toISOString() };
  await writeFile(accountPath(newId), JSON.stringify(account), { mode: 0o600 });
  const flags = `HttpOnly; SameSite=Strict; Path=/; Max-Age=31536000${secureCookie ? '; Secure' : ''}`;
  res.setHeader('Set-Cookie', `lp_user=${newId}; ${flags}`);
  return { id: newId, account };
}
async function listWithdrawals() {
  let files;
  try { files = await readdir(withdrawalsDir); }
  catch (error) { if (error.code === 'ENOENT') return []; throw error; }
  const records = await Promise.all(files.filter(file => /^[a-f0-9]{32}\.json$/.test(file)).map(async file => {
    try {
      const item = JSON.parse(await readFile(path.join(withdrawalsDir, file), 'utf8'));
      const { privateData, ...metadata } = item;
      return { ...metadata, ...JSON.parse(openText(privateData)) };
    } catch { return null; }
  }));
  return records.filter(Boolean).sort((a, b) => b.createdAt.localeCompare(a.createdAt));
}

function receiptMetadataPath(id) { return path.join(receiptsDir, `${id}.json`); }
function receiptImagePath(id) { return path.join(receiptsDir, `${id}.enc`); }

function creditVerifiedReferral(userId, receiptId, creditedAt) {
  const task = referralCreditQueue.then(async () => {
    const referred = await readAccount(userId);
    if (!referred?.referrerCode) return;
    const referrer = (await listAccounts()).find(item => item.referralCode === referred.referrerCode);
    if (!referrer) return;
    const credits = Array.isArray(referrer.referralCredits) ? referrer.referralCredits : [];
    if (!credits.some(item => item.userId === userId)) {
      credits.push({ userId, receiptId, amountKobo: 50_000, creditedAt });
      referrer.referralCredits = credits;
      referrer.referralEarningsKobo = (Number.isSafeInteger(referrer.referralEarningsKobo) ? referrer.referralEarningsKobo : 0) + 50_000;
      referrer.balanceKobo = (Number.isSafeInteger(referrer.balanceKobo) ? referrer.balanceKobo : 0) + 50_000;
      await writeFile(accountPath(referrer.id), JSON.stringify(referrer), { mode: 0o600 });
    }
    if (referred.referralBonusCredited !== true) {
      referred.referralBonusCredited = true;
      referred.referralBonusCreditedAt = creditedAt;
      await writeFile(accountPath(userId), JSON.stringify(referred), { mode: 0o600 });
    }
  });
  referralCreditQueue = task.catch(() => {});
  return task;
}

async function saveEncryptedReceipt(id, bytes) {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', encryptionKey, iv);
  const encrypted = Buffer.concat([cipher.update(bytes), cipher.final()]);
  const record = Buffer.concat([iv, cipher.getAuthTag(), encrypted]);
  await writeFile(receiptImagePath(id), record, { mode: 0o600 });
}

async function loadEncryptedReceipt(id) {
  const record = await readFile(receiptImagePath(id));
  if (record.length < 29) throw new Error('Invalid encrypted receipt record');
  const decipher = createDecipheriv('aes-256-gcm', encryptionKey, record.subarray(0, 12));
  decipher.setAuthTag(record.subarray(12, 28));
  return Buffer.concat([decipher.update(record.subarray(28)), decipher.final()]);
}

async function readReceiptMetadata(id) {
  try { return JSON.parse(await readFile(receiptMetadataPath(id), 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return null; throw error; }
}

async function listReceipts() {
  let files;
  try { files = await readdir(receiptsDir); }
  catch (error) { if (error.code === 'ENOENT') return []; throw error; }
  const records = await Promise.all(files.filter(file => /^[a-f0-9]{32}\.json$/.test(file)).map(async file => {
    try { return JSON.parse(await readFile(path.join(receiptsDir, file), 'utf8')); }
    catch { return null; }
  }));
  return records.filter(Boolean).sort((a, b) => b.createdAt.localeCompare(a.createdAt));
}

function validReceiptImage(mimeType, bytes) {
  if (mimeType === 'image/png') return bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex')) ? 'png' : null;
  if (mimeType === 'image/jpeg') return bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff ? 'jpg' : null;
  return null;
}

function receiptRateAllowed(req) {
  const ip = req.socket.remoteAddress ?? 'unknown';
  const item = uploadCounts.get(ip) ?? { count: 0, resetAt: Date.now() + 60 * 60 * 1000 };
  if (item.resetAt <= Date.now()) { item.count = 0; item.resetAt = Date.now() + 60 * 60 * 1000; }
  if (item.count >= 10) return false;
  item.count++;
  uploadCounts.set(ip, item);
  return true;
}

async function serveFile(req, res) {
  let requested = decodeURIComponent(new URL(req.url, 'http://localhost').pathname);
  if (requested === '/') requested = '/index.html';
  const file = path.resolve(webRoot, `.${requested}`);
  if (!file.startsWith(`${webRoot}${path.sep}`) && file !== path.join(webRoot, 'index.html')) {
    res.writeHead(403); res.end(); return;
  }
  try {
    const data = await readFile(file);
    const ext = path.extname(file).toLowerCase();
    const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.css': 'text/css', '.png': 'image/png', '.ico': 'image/x-icon', '.svg': 'image/svg+xml', '.wasm': 'application/wasm' };
    res.writeHead(200, { 'Content-Type': `${types[ext] ?? 'application/octet-stream'}; charset=utf-8`, 'X-Content-Type-Options': 'nosniff' });
    res.end(data);
  } catch {
    res.writeHead(404); res.end('Not found');
  }
}

const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://localhost');
    if (req.method === 'OPTIONS') { res.writeHead(204); res.end(); return; }

    if (url.pathname === '/api/health' && req.method === 'GET') {
      json(res, 200, { ok: true }); return;
    }

    if (url.pathname === '/api/account' && req.method === 'GET') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      const current = await currentAccount(req, res, true);
      const referredAccounts = (await listAccounts()).filter(item => item.referrerCode === current.account.referralCode);
      json(res, 200, {
        referralCode: current.account.referralCode,
        referredCount: referredAccounts.length,
        successfulReferralCount: referredAccounts.filter(item => item.referralBonusCredited === true).length,
        balanceKobo: Number.isSafeInteger(current.account.balanceKobo) ? current.account.balanceKobo : 0,
        referralEarningsKobo: Number.isSafeInteger(current.account.referralEarningsKobo) ? current.account.referralEarningsKobo : 0,
        referrerCode: current.account.referrerCode,
      }); return;
    }

    if (url.pathname === '/api/account/referral' && req.method === 'POST') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      const current = await currentAccount(req, res, true);
      const body = await readBody(req);
      const code = String(body.referralCode ?? '').trim().toUpperCase();
      if (!/^[A-F0-9]{10}$/.test(code)) { json(res, 400, { error: 'Enter a valid 10-character referral code' }); return; }
      if (current.account.referrerCode) { json(res, 409, { error: 'A referral code has already been applied to this account' }); return; }
      if (code === current.account.referralCode) { json(res, 400, { error: 'You cannot refer yourself' }); return; }
      const referrer = (await listAccounts()).find(item => item.referralCode === code);
      if (!referrer) { json(res, 404, { error: 'Referral code not found' }); return; }
      current.account.referrerCode = code;
      await writeFile(accountPath(current.id), JSON.stringify(current.account), { mode: 0o600 });
      json(res, 200, { ok: true, referrerCode: code }); return;
    }

    if (url.pathname === '/api/withdrawals' && req.method === 'GET') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      const current = await currentAccount(req, res, false);
      if (!current) { json(res, 200, { withdrawals: [] }); return; }
      const withdrawals = (await listWithdrawals())
        .filter(item => item.accountCode === current.account.referralCode)
        .map(({ id, amount, status, createdAt, reviewedAt }) => ({
          id, amount, status, createdAt, reviewedAt: reviewedAt ?? null,
        }));
      json(res, 200, { withdrawals }); return;
    }

    if (url.pathname === '/api/withdrawals' && req.method === 'POST') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      const current = await currentAccount(req, res, true);
      const body = await readBody(req);
      if (body.termsAccepted !== true) { json(res, 400, { error: 'Confirm the withdrawal details before submitting' }); return; }
      const name = String(body.accountName ?? '').trim();
      const bank = String(body.bank ?? '').trim();
      const accountNumber = String(body.accountNumber ?? '').replace(/\s/g, '');
      const amount = Number(body.amount);
      if (name.length < 2 || name.length > 80) { json(res, 400, { error: 'Enter the account holder name' }); return; }
      if (!['Zenith Bank', 'OPay', 'PalmPay', 'Access Bank', 'Union Bank'].includes(bank)) { json(res, 400, { error: 'Choose a supported bank' }); return; }
      if (!/^\d{6,20}$/.test(accountNumber)) { json(res, 400, { error: 'Enter a valid account number' }); return; }
      if (!Number.isSafeInteger(amount) || amount < 1 || amount > 100000000) { json(res, 400, { error: 'Enter a valid withdrawal amount' }); return; }
      await mkdir(withdrawalsDir, { recursive: true, mode: 0o700 });
      const id = randomBytes(16).toString('hex');
      const createdAt = new Date().toISOString();
      const record = {
        id, accountCode: current.account.referralCode, amount, status: 'pending', createdAt,
        privateData: sealText(JSON.stringify({ accountName: name, bank, accountNumber })),
      };
      await writeFile(withdrawalMetadataPath(id), JSON.stringify(record), { mode: 0o600 });
      json(res, 201, { id, status: record.status, createdAt }); return;
    }

    if (url.pathname.startsWith('/api/admin/')) {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }

      if (url.pathname === '/api/admin/session' && req.method === 'POST') {
        const ip = req.socket.remoteAddress ?? 'unknown';
        const block = loginFailures.get(ip);
        if (block && block.until > Date.now()) { json(res, 429, { error: 'Try again later' }); return; }
        const body = await readBody(req);
        if (!equalSecret(String(body.password ?? ''), adminPassword)) {
          const failures = (block?.count ?? 0) + 1;
          loginFailures.set(ip, { count: failures, until: failures >= 5 ? Date.now() + 15 * 60 * 1000 : 0 });
          json(res, 401, { error: 'Invalid admin password' }); return;
        }
        loginFailures.delete(ip);
        const token = randomBytes(32).toString('base64url');
        sessions.set(token, Date.now() + sessionMaxAgeMs);
        const flags = `HttpOnly; SameSite=Strict; Path=/; Max-Age=${sessionMaxAgeMs / 1000}${secureCookie ? '; Secure' : ''}`;
        res.writeHead(204, { 'Set-Cookie': `lp_admin=${encodeURIComponent(token)}; ${flags}`, 'Cache-Control': 'no-store' });
        res.end(); return;
      }

      if (url.pathname === '/api/admin/session' && req.method === 'DELETE') {
        const token = cookieValue(req, 'lp_admin');
        sessions.delete(token);
        res.writeHead(204, { 'Set-Cookie': 'lp_admin=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0', 'Cache-Control': 'no-store' });
        res.end(); return;
      }

      if (!isAdmin(req)) { json(res, 401, { error: 'Admin sign-in required' }); return; }
      if (url.pathname === '/api/admin/withdrawals' && req.method === 'GET') {
        json(res, 200, { withdrawals: await listWithdrawals() }); return;
      }
      const withdrawalStatus = url.pathname.match(/^\/api\/admin\/withdrawals\/([a-f0-9]{32})\/status$/);
      if (withdrawalStatus && req.method === 'POST') {
        const file = withdrawalMetadataPath(withdrawalStatus[1]);
        let withdrawal;
        try { withdrawal = JSON.parse(await readFile(file, 'utf8')); }
        catch (error) { if (error.code === 'ENOENT') { json(res, 404, { error: 'Withdrawal request not found' }); return; } throw error; }
        const body = await readBody(req);
        if (!['approved', 'rejected', 'paid'].includes(body.status)) { json(res, 400, { error: 'Choose approved, rejected, or paid' }); return; }
        withdrawal.status = body.status;
        withdrawal.reviewedAt = new Date().toISOString();
        await writeFile(file, JSON.stringify(withdrawal), { mode: 0o600 });
        json(res, 200, { id: withdrawal.id, status: withdrawal.status, reviewedAt: withdrawal.reviewedAt }); return;
      }
      if (url.pathname === '/api/admin/receipts' && req.method === 'GET') {
        const receipts = await listReceipts();
        json(res, 200, { receipts }); return;
      }
      const adminDeleteReceipt = url.pathname.match(/^\/api\/admin\/receipts\/([a-f0-9]{32})$/);
      if (adminDeleteReceipt && req.method === 'DELETE') {
        const receipt = await readReceiptMetadata(adminDeleteReceipt[1]);
        if (!receipt) { json(res, 404, { error: 'Receipt not found' }); return; }
        try { await unlink(receiptImagePath(receipt.id)); }
        catch (error) { if (error.code !== 'ENOENT') throw error; }
        await unlink(receiptMetadataPath(receipt.id));
        json(res, 200, { id: receipt.id, deleted: true }); return;
      }
      const adminReceiptFile = url.pathname.match(/^\/api\/admin\/receipts\/([a-f0-9]{32})\/file$/);
      if (adminReceiptFile && req.method === 'GET') {
        const receipt = await readReceiptMetadata(adminReceiptFile[1]);
        if (!receipt) { json(res, 404, { error: 'Receipt not found' }); return; }
        const file = await loadEncryptedReceipt(receipt.id);
        res.writeHead(200, {
          'Content-Type': receipt.mimeType,
          'Content-Length': file.length,
          'Cache-Control': 'no-store',
          'X-Content-Type-Options': 'nosniff',
          'Content-Disposition': 'inline',
        });
        res.end(file); return;
      }
      const adminReceiptStatus = url.pathname.match(/^\/api\/admin\/receipts\/([a-f0-9]{32})\/status$/);
      if (adminReceiptStatus && req.method === 'POST') {
        const receipt = await readReceiptMetadata(adminReceiptStatus[1]);
        if (!receipt) { json(res, 404, { error: 'Receipt not found' }); return; }
        const body = await readBody(req);
        if (!['approved', 'rejected'].includes(body.status)) { json(res, 400, { error: 'Choose approved or rejected' }); return; }
        receipt.status = body.status;
        receipt.reviewedAt = new Date().toISOString();
        await writeFile(receiptMetadataPath(receipt.id), JSON.stringify(receipt), { mode: 0o600 });
        if (body.status === 'approved' && receipt.userId) {
          await creditVerifiedReferral(receipt.userId, receipt.id, receipt.reviewedAt);
        }
        json(res, 200, { id: receipt.id, status: receipt.status, reviewedAt: receipt.reviewedAt }); return;
      }
      if (url.pathname === '/api/admin/recipient' && req.method === 'GET') {
        const value = await loadRecipient();
        json(res, 200, {
          configured: Boolean(value),
          masked: value ? `••••••${value.accountNumber.slice(-4)}` : null,
          accountName: value?.accountName ?? 'Safe Haven',
        }); return;
      }
      if (url.pathname === '/api/admin/recipient' && req.method === 'PUT') {
        const body = await readBody(req);
        const current = await loadRecipient();
        const submittedNumber = String(body.accountNumber ?? '').replace(/\s/g, '');
        const accountNumber = submittedNumber || current?.accountNumber || '';
        const accountName = String(body.accountName ?? current?.accountName ?? 'Safe Haven').trim();
        if (!/^\d{10}$/.test(accountNumber)) { json(res, 400, { error: 'Enter a valid 10-digit account number' }); return; }
        if (accountName.length < 2 || accountName.length > 80) { json(res, 400, { error: 'Enter a recipient name between 2 and 80 characters' }); return; }
        await saveRecipient(accountNumber, accountName);
        json(res, 200, { configured: true, masked: `••••••${accountNumber.slice(-4)}`, accountName }); return;
      }
      if (url.pathname === '/api/admin/recipient' && req.method === 'DELETE') {
        try { await unlink(recipientFile); } catch (error) { if (error.code !== 'ENOENT') throw error; }
        json(res, 200, { configured: false, masked: null }); return;
      }
      json(res, 404, { error: 'Not found' }); return;
    }

    if (url.pathname === '/api/receipts' && req.method === 'POST') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      if (!await loadRecipient()) { json(res, 503, { error: 'Recipient account is not configured' }); return; }
      if (!receiptRateAllowed(req)) { json(res, 429, { error: 'Too many receipts. Try again later.' }); return; }
      const body = await readBody(req, Math.ceil(maxReceiptBytes * 1.5) + 32_000);
      if (body.termsAccepted !== true) { json(res, 400, { error: 'Accept the terms before submitting a receipt' }); return; }
      if (!Number.isInteger(body.amount) || body.amount < 1 || body.amount > 100_000) { json(res, 400, { error: 'Invalid registration amount' }); return; }
      if (typeof body.fileData !== 'string' || body.fileData.length > Math.ceil(maxReceiptBytes * 1.4)) { json(res, 413, { error: 'Receipt must be smaller than 5 MB' }); return; }
      const bytes = Buffer.from(body.fileData, 'base64');
      if (bytes.length < 1 || bytes.length > maxReceiptBytes || bytes.toString('base64') !== body.fileData) { json(res, 400, { error: 'Invalid receipt data' }); return; }
      const extension = validReceiptImage(body.mimeType, bytes);
      if (!extension) { json(res, 400, { error: 'Only valid JPG and PNG receipt images are accepted' }); return; }
      await mkdir(receiptsDir, { recursive: true, mode: 0o700 });
      const id = randomBytes(16).toString('hex');
      const createdAt = new Date().toISOString();
      const current = await currentAccount(req, res, true);
      const receipt = { id, userId: current.id, amount: body.amount, mimeType: body.mimeType, extension, createdAt, status: 'pending' };
      await saveEncryptedReceipt(id, bytes);
      await writeFile(receiptMetadataPath(id), JSON.stringify(receipt), { mode: 0o600 });
      json(res, 201, { id, status: receipt.status, createdAt }); return;
    }

    const publicReceiptStatus = url.pathname.match(/^\/api\/receipts\/([a-f0-9]{32})\/status$/);
    if (publicReceiptStatus && req.method === 'GET') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      const current = await currentAccount(req, res, false);
      if (!current) { json(res, 404, { error: 'Receipt not found' }); return; }
      const receipt = await readReceiptMetadata(publicReceiptStatus[1]);
      if (!receipt || receipt.userId !== current.id) { json(res, 404, { error: 'Receipt not found' }); return; }
      json(res, 200, { id: receipt.id, status: receipt.status, reviewedAt: receipt.reviewedAt ?? null }); return;
    }

    if (url.pathname === '/api/recipient' && req.method === 'GET') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      const value = await loadRecipient();
      if (!value) { json(res, 503, { error: 'Recipient account is not configured' }); return; }
      json(res, 200, { accountNumber: value.accountNumber, accountName: value.accountName }); return;
    }

    if (url.pathname === '/api/recipient' && req.method === 'POST') {
      if (!originAllowed(req)) { json(res, 403, { error: 'Origin not allowed' }); return; }
      const body = await readBody(req);
      if (body.termsAccepted !== true) { json(res, 400, { error: 'Accept the terms before requesting payment details' }); return; }
      const value = await loadRecipient();
      if (!value) { json(res, 503, { error: 'Recipient account is not configured' }); return; }
      json(res, 200, { accountNumber: value.accountNumber, accountName: value.accountName }); return;
    }

    if (req.method === 'GET' || req.method === 'HEAD') { await serveFile(req, res); return; }
    json(res, 404, { error: 'Not found' });
  } catch (error) {
    console.error(error);
    if (!res.headersSent) json(res, 500, { error: 'Server error' });
    else res.destroy();
  }
});

server.listen(port, host, () => console.log(`LinkPadi service listening on http://${host}:${port}`));
