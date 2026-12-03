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
    APP_ORIGIN: 'https://stale-config.example/',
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
    body: JSON.stringify({ accountNumber: '0000000000', accountName: 'Safe Haven' }),
  });
  assert.equal(saveRecipient.status, 200, 'admin can save a recipient account');

  const visibleAccount = await request('/api/recipient', {
    headers: { Origin: origin },
  });
  assert.equal(visibleAccount.status, 200, 'same-origin page can load the recipient account for display');
  const visibleRecipient = await visibleAccount.json();
  assert.equal(visibleRecipient.accountNumber, '0000000000');
  assert.equal(visibleRecipient.accountName, 'Safe Haven');

  const updateRecipientName = await request('/api/admin/recipient', {
    method: 'PUT', headers: adminHeaders(cookie),
    body: JSON.stringify({ accountName: 'Safe Haven Updated' }),
  });
  assert.equal(updateRecipientName.status, 200, 'admin can update the recipient name without changing the number');
  const updatedRecipient = await request('/api/recipient', { headers: { Origin: origin } });
  assert.deepEqual(await updatedRecipient.json(), {
    accountNumber: '0000000000', accountName: 'Safe Haven Updated',
  });
  const crossOriginVisibleAccount = await request('/api/recipient', {
    headers: { Origin: 'https://not-the-app.example' },
  });
  assert.equal(crossOriginVisibleAccount.status, 403, 'recipient account display remains same-origin only');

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

  const firstProfileResponse = await request('/api/account');
  assert.equal(firstProfileResponse.status, 200, 'same-origin GET without an Origin header should create a user account');
  const firstUserCookie = firstProfileResponse.headers.get('set-cookie')?.split(';')[0];
  const firstProfile = await firstProfileResponse.json();
  assert.match(firstProfile.referralCode, /^[A-F0-9]{10}$/, 'user receives a permanent referral code');
  assert.equal(firstProfile.balanceKobo, 0, 'new user balance starts at zero');
  assert.ok(firstUserCookie, 'user account should be bound to a private cookie');

  const secondProfileResponse = await request('/api/account');
  const secondUserCookie = secondProfileResponse.headers.get('set-cookie')?.split(';')[0];
  const secondProfile = await secondProfileResponse.json();
  const applyReferral = await request('/api/account/referral', {
    method: 'POST', headers: { ...adminHeaders(secondUserCookie), Origin: origin },
    body: JSON.stringify({ referralCode: firstProfile.referralCode }),
  });
  assert.equal(applyReferral.status, 200, 'new user can apply a valid referral code');
  const referralCount = await request('/api/account', { headers: { Origin: origin, Cookie: firstUserCookie } });
  const referralProfile = await referralCount.json();
  assert.equal(referralProfile.referredCount, 1, 'referrer count reflects accepted code');
  assert.equal(referralProfile.successfulReferralCount, 0, 'accepted referral is not successful before deposit approval');
  const selfReferral = await request('/api/account/referral', {
    method: 'POST', headers: { ...adminHeaders(firstUserCookie), Origin: origin },
    body: JSON.stringify({ referralCode: firstProfile.referralCode }),
  });
  assert.equal(selfReferral.status, 400, 'self-referral is rejected');

  const withdrawal = await request('/api/withdrawals', {
    method: 'POST', headers: { ...adminHeaders(firstUserCookie), Origin: origin },
    body: JSON.stringify({ termsAccepted: true, accountName: 'Test User', bank: 'OPay', accountNumber: '0123456789', amount: 500 }),
  });
  assert.equal(withdrawal.status, 201, 'valid withdrawal request is submitted');
  const withdrawalId = (await withdrawal.json()).id;
  const userWithdrawalList = await request('/api/withdrawals', {
    headers: { Origin: origin, Cookie: firstUserCookie },
  });
  assert.equal((await userWithdrawalList.json()).withdrawals[0].status, 'pending', 'requester sees a pending withdrawal');
  const withdrawalInboxResponse = await request('/api/admin/withdrawals', { headers: adminHeaders(cookie) });
  assert.equal(withdrawalInboxResponse.status, 200, 'withdrawal inbox is admin protected');
  const withdrawalInbox = await withdrawalInboxResponse.json();
  assert.equal(withdrawalInbox.withdrawals[0].id, withdrawalId);
  assert.equal(withdrawalInbox.withdrawals[0].accountNumber, '0123456789', 'admin sees submitted payout details');
  assert.equal('privateData' in withdrawalInbox.withdrawals[0], false, 'encrypted payload is never returned');
  const reviewWithdrawal = await request(`/api/admin/withdrawals/${withdrawalId}/status`, {
    method: 'POST', headers: adminHeaders(cookie), body: JSON.stringify({ status: 'approved' }),
  });
  assert.equal(reviewWithdrawal.status, 200, 'admin can review withdrawal requests');
  const reviewedWithdrawalList = await request('/api/withdrawals', {
    headers: { Origin: origin, Cookie: firstUserCookie },
  });
  assert.equal((await reviewedWithdrawalList.json()).withdrawals[0].status, 'approved', 'requester sees admin approval');

  const pngHeader = Buffer.from('89504e470d0a1a0a', 'hex');
  const upload = await request('/api/receipts', {
    method: 'POST', headers: { ...adminHeaders(secondUserCookie), Origin: origin },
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

  const userStatus = await request(`/api/receipts/${receiptId}/status`, {
    headers: { Origin: origin, Cookie: secondUserCookie },
  });
  assert.equal((await userStatus.json()).status, 'approved', 'user can receive admin review status');
  const privateReceiptStatus = await request(`/api/receipts/${receiptId}/status`, {
    headers: { Origin: origin, Cookie: firstUserCookie },
  });
  assert.equal(privateReceiptStatus.status, 404, 'another user cannot see this receipt status');
  const creditedProfileResponse = await request('/api/account', {
    headers: { Origin: origin, Cookie: firstUserCookie },
  });
  const creditedProfile = await creditedProfileResponse.json();
  assert.equal(creditedProfile.balanceKobo, 50_000, 'referrer receives the ₦500 bonus in available balance');
  assert.equal(creditedProfile.referralEarningsKobo, 50_000, 'referral earnings reflect the verified bonus');
  assert.equal(creditedProfile.successfulReferralCount, 1, 'verified referral is counted as successful');
  const duplicateApproval = await request(`/api/admin/receipts/${receiptId}/status`, {
    method: 'POST', headers: adminHeaders(cookie), body: JSON.stringify({ status: 'approved' }),
  });
  assert.equal(duplicateApproval.status, 200, 'admin can safely re-open an approved receipt');
  const afterDuplicateApproval = await request('/api/account', {
    headers: { Origin: origin, Cookie: firstUserCookie },
  });
  assert.equal((await afterDuplicateApproval.json()).balanceKobo, 50_000, 'duplicate approval never credits a second bonus');

  const deleteReceipt = await request(`/api/admin/receipts/${receiptId}`, {
    method: 'DELETE', headers: adminHeaders(cookie),
  });
  assert.equal(deleteReceipt.status, 200, 'admin can delete a reviewed receipt');
  const deletedStatus = await request(`/api/receipts/${receiptId}/status`, {
    headers: { Origin: origin, Cookie: secondUserCookie },
  });
  assert.equal(deletedStatus.status, 404, 'deleting a receipt removes it for the user as well');

  const removeRecipient = await request('/api/admin/recipient', {
    method: 'DELETE', headers: adminHeaders(cookie),
  });
  assert.equal(removeRecipient.status, 200, 'admin can remove the recipient account');
  const removedAccount = await request('/api/recipient', {
    method: 'POST', headers: { Origin: origin, 'Content-Type': 'application/json' },
    body: JSON.stringify({ termsAccepted: true }),
  });
  assert.equal(removedAccount.status, 503, 'removed recipient is no longer disclosed');
  console.log('LinkPadi API smoke test passed: recipient privacy, admin login, referrals, encrypted withdrawal submissions, receipt upload/view, and review status round-trips.');
} finally {
  server.kill();
  await rm(tempDir, { recursive: true, force: true });
}
