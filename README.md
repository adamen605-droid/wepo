# LinkPadi

Flutter web client plus a same-origin Node.js service. The client is wired to the service for the recipient account, admin sign-in, and receipt review. This repository does not yet implement shared referral bonuses, a server-side wallet, or payment-provider verification; an uploaded receipt still requires human review.

## Local run

1. Install Flutter and Node.js.
2. Run `flutter pub get`.
3. Set `ADMIN_PASSWORD` to a unique value of at least 16 characters and `RECIPIENT_ENCRYPTION_KEY` to 64 random hexadecimal characters. Do not commit either secret.
4. Set `APP_ORIGIN=http://127.0.0.1:8080` and `COOKIE_SECURE=false`, then run `flutter build web` and `npm start`.
5. Open `http://127.0.0.1:8080`. Use the profile icon 12 times to open the administrator sign-in.

Run `npm test` for the API smoke test.

## Deploy as one Render web service

The repository's `Dockerfile` builds Flutter's web bundle and runs the Node service, so use **New → Web Service** and select **Docker**. Set the health check path to `/api/health`. The Docker image serves both the site and `/api` from one origin.

In Render's environment settings, set:

- `ADMIN_PASSWORD`: a unique secret of at least 16 characters.
- `RECIPIENT_ENCRYPTION_KEY`: 64 hexadecimal characters (32 random bytes); keep a secure backup because changing or losing it makes the saved recipient account unreadable.
- `APP_ORIGIN`: the exact HTTPS origin Render assigns to this service, with no trailing slash (for example, `https://your-service.onrender.com`).
- `COOKIE_SECURE`: `true`.
- `PRIVATE_DATA_DIR`: `/var/data`.

Render supplies `PORT`; the service binds to it. After deployment, open the service URL and verify `/api/health` returns `{"ok":true}`. Then sign in through the 12-tap profile shortcut and configure the recipient account from the admin screen. Do not put the account number in the Flutter source.

### Free-tier storage and availability warning

Render Free web services sleep after 15 minutes without traffic and may take about a minute to wake. Their filesystem is ephemeral: receipt files and the encrypted recipient file can be lost on sleep, restart, or redeploy. Free web services cannot attach persistent disks. Therefore this file-backed setup is suitable for a trial only—not for retaining real payment or withdrawal records. For durable use, move data into a persistent database (and update the service to use it) or use a paid service with a persistent disk mounted at `/var/data`. Render documents that Free Postgres databases expire after 30 days, so they are not a permanent free storage solution.

## Current functional limits

Receipt uploads go to the admin inbox, and admins can update receipt review status. The withdrawal screen is currently local UI state, not a request queue stored for admins. The app does not verify bank transfers or calculate/credit referral rewards server-side. Those need authenticated backend endpoints and persistent shared storage before real users or funds are involved.
