# DartNative Go Push Sender (Next.js / Vercel)

Replaces the Firebase Cloud Function `sendPushApi` with a lightweight Next.js App Router app that deploys on Vercel without requiring GCP Blaze / Cloud Functions.

Uses Node's built-in `crypto` + `fetch` (no `firebase-admin` dependency) to:
1. Mint a short-lived Google OAuth2 access token from `FIREBASE_SERVICE_ACCOUNT_JSON`.
2. Look up `push_devices/<goPushToken>` in Firestore via the REST API.
3. Send the notification via the FCM HTTP v1 API and update `lastSentAt`.

## Deploy to Vercel

1. Import this repo in Vercel and set **Root Directory** to `tools/push-sender`.
2. Add the environment variable:
   - **`FIREBASE_SERVICE_ACCOUNT_JSON`**: paste the **raw JSON contents** of your Firebase service account key file.
3. Deploy.

## Local Development

```sh
cd tools/push-sender
cp .env.example .env.local   # fill in FIREBASE_SERVICE_ACCOUNT_JSON
npm install
npm run dev
```

## API

```sh
curl -X POST https://<your-app>.vercel.app/api/send-push \
  -H 'Content-Type: application/json' \
  -d '{"goPushToken":"dgo_...","title":"Hi","body":"It works","validateOnly":false}'
```

Responses:
- `200`: `{"ok":true,"messageId":"projects/dartnative-go/messages/...","dryRun":false}`
- `400`: validation error
- `404`: unknown `goPushToken` or no `fcmToken`
- `500`: missing env var / OAuth / Firestore / FCM error
