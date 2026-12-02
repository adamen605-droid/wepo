import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtemp, rm, mkdir } from 'node:fs/promises';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const serverEntry = path.join(path.dirname(fileURLToPath(import.meta.url)), 'index.mjs');
const tempDir = await mkdtemp(path.join(os.tmpdir(), 'linkpadi-smoke-'));
const privateDir = path.join(tempDir, 'private');
const webRoot = path.join(tempDir, 'public');
await mkdir(webRoot, { recursive: true });

const portProbe = net.createServer();
await new Promise(resolve => portProbe.listen(0, '127.0.0.1', resolve));
const port = portProbe.address().port;
await new Promise(resolve => portProbe.close(resolve));
const origin = `http://127.0.0.1:${port}`;
const server = spawn(process.execPath, [serverEntry], {
  env: {
    ...process.env,
    ADMIN_PASSWORD: 'smoke-test-password-unique',
    RECIPIENT_ENCRYPTION_KEY: 'a'.repeat(64),
    APP_ORIGIN: origin,
    COOKIE_SECURE: 'false',
    HOST: '127.0.0.1',
    PORT: String(port),
    PRIVATE_DATA_DIR: privateDir,
    WEB_ROOT: webRoot,
  },
  stdio: 'ignore',
});

const request = (url, options = {}) => fetch(`${origin}${url}`, options);
const adminHeaders = cookie => ({ Origin: origin, Cookie: cookie, 'Content-Type': 'application/json' });

try {
  let ready = false;
  for (let attempt = 0; attempt < 50; attempt++) {
    try {
      const health = await request('/api/health');
      ready = health.ok;
      if (ready) break;
    } catch {}
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.ok(ready, 'API server should become ready');

  const noRecipient = await request('/api/recipient', {
    method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
    body: JSON.stringify({ termsAccepted: true }),
  });
  assert.equal(noRecipient.status, 503, 'recipient must be configured before payment');

  const login = await request('/api/admin/session', {
    method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
    body: JSON.stringify({ password: 'smoke-test-password-unique' }),
  });
  assert.equal(login.status, 204, 'admin login should succeed');
  const cookie = login.headers.get('set-cookie')?.split(';')[0];
  assert.ok(cookie, 'admin login should set an HttpOnly session cookie');

  const saveRecipient = await request('/api/admin/recipient', {
    method: 'PUT', headers: adminHeaders(cookie),
    body: JSON.stringify({ accountNumber: '0000000000' }),
  });
  assert.equal(saveRecipient.status, 200, 'admin can save a recipient account');

  const crossOrigin = await request('/api/recipient', {
    method: 'POST', headers: { Origin: 'https://not-the-app.example', 'Content-Type': 'application/json' },
    body: JSON.stringify({ termsAccepted: true }),
  });
  assert.equal(crossOrigin.status, 403, 'recipient account must not be disclosed cross-origin');

  const accountResponse = await request('/api/recipient', {
    method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
    body: JSON.stringify({ termsAccepted: true }),
  });
  assert.equal(accountResponse.status, 200, 'same-origin user can request configured account');
  assert.equal((await accountResponse.json()).accountNumber, '0000000000');

  const pngHeader = Buffer.from('89504e470d0a1a0a', 'hex');
  const upload = await request('/api/receipts', {
    method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
    body: JSON.stringify({ termsAccepted: true, amount: 1000, mimeType: 'image/png', fileData: pngHeader.toString('base64') }),
  });
  assert.equal(upload.status, 201, 'user receipt should be accepted');
  const receiptId = (await upload.json()).id;

  const adminReceipts = await request('/api/admin/receipts', { headers: adminHeaders(cookie) });
  assert.equal(adminReceipts.status, 200, 'admin can view receipt inbox');
  assert.equal((await adminReceipts.json()).receipts[0].id, receiptId);

  const privateImage = await request(`/api/admin/receipts/${receiptId}/file`, { headers: adminHeaders(cookie) });
  assert.equal(privateImage.status, 200, 'admin can view uploaded receipt');
  assert.deepEqual(Buffer.from(await privateImage.arrayBuffer()), pngHeader);

  const approve = await request(`/api/admin/receipts/${receiptId}/status`, {
    method: 'POST', headers: adminHeaders(cookie), body: JSON.stringify({ status: 'approved' }),
  });
  assert.equal(approve.status, 200, 'admin can review the receipt');

  const userStatus = await request(`/api/receipts/${receiptId}/status`);
  assert.equal((await userStatus.json()).status, 'approved', 'user can receive admin review status');

  const removeRecipient = await request('/api/admin/recipient', {
    method: 'DELETE', headers: adminHeaders(cookie),
  });
  assert.equal(removeRecipient.status, 200, 'admin can remove the recipient account');
  const removedAccount = await request('/api/recipient', {
    method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
    body: JSON.stringify({ termsAccepted: true }),
  });
  assert.equal(removedAccount.status, 503, 'removed recipient is no longer disclosed');
  console.log('LinkPadi API smoke test passed: admin login, protected recipient, private receipt upload/view, and review status round-trip.');
} finally {
  server.kill();
  await rm(tempDir, { recursive: true, force: true });
}
