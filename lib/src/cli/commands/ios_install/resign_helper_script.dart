/// Node helper that drives the `ipa-resign` library (the same engine Expo
/// Orbit uses, see expo/orbit#372) to sign in with an Apple ID and re-sign an
/// IPA for one device.
///
/// The Dart CLI writes this script into its cache dir, installs `ipa-resign`
/// next to it once, and talks to it over a line protocol on stdout:
///
///   progress: <step> [detail]
///   retry: {"attempt":1,...}
///   need-2fa: {"authMode":"sms"|"trustedDevice"}
///   result: {"resignedIpaPath":...}
///   error: {"code":...,"message":...}
///
/// Secrets never travel on argv: the password comes from
/// `DNGO_APPLE_PASSWORD`, and a 2FA code is read from stdin when requested.
library;

/// Pinned so a library update can't silently change signing behaviour.
const String kIpaResignVersion = '0.0.29';

const String kResignHelperScript = r'''
import readline from 'node:readline';
import {
  configureRetryPolicy,
  getSignedInAppleIdAsync,
  hasSavedPasswordAsync,
  resignIpaAsync,
  signInAsync,
  signOutAsync,
  submitTwoFactorCodeAsync,
} from 'ipa-resign';

const emit = (kind, payload) =>
  process.stdout.write(`${kind}: ${typeof payload === 'string' ? payload : JSON.stringify(payload)}\n`);

const args = Object.fromEntries(
  process.argv.slice(2).map((a) => {
    const m = /^--([^=]+)(?:=(.*))?$/.exec(a);
    return m ? [m[1], m[2] ?? 'true'] : [a, 'true'];
  }),
);

const rl = readline.createInterface({ input: process.stdin });
const lines = rl[Symbol.asyncIterator]();
const readLine = async () => ((await lines.next()).value ?? '').trim();

configureRetryPolicy({
  onRetry: ({ attempt, maxAttempts, delayMs, status }) =>
    emit('retry', { attempt, maxAttempts, delayMs, status }),
});

const isAuthError = (e) =>
  e?.code === 'APPLE_AUTH_REQUIRED' || /session|expired|-22411|unauthori[sz]ed/i.test(e?.message ?? '');

async function signIn(appleId) {
  const password = process.env.DNGO_APPLE_PASSWORD;
  const preferSms = args['prefer-sms'] === 'true';
  if (!password && !(await hasSavedPasswordAsync(appleId))) {
    throw Object.assign(new Error('Not signed in, or the Apple session expired.'), { code: 'APPLE_AUTH_REQUIRED' });
  }
  try {
    await signInAsync({ appleId, password: password || undefined, preferSms, rememberPassword: true });
  } catch (e) {
    if (e?.code !== 'APPLE_TWO_FACTOR_REQUIRED') throw e;
    emit('need-2fa', { authMode: e.authMode ?? e.details?.authMode ?? 'trustedDevice' });
    const code = await readLine();
    if (!code) throw new Error('No two-factor code provided.');
    await submitTwoFactorCodeAsync({ appleId, password: password || undefined, code, preferSms, rememberPassword: true });
  }
}

async function ensureSignedIn(appleId) {
  const current = await getSignedInAppleIdAsync();
  if (current === appleId && args['force-login'] !== 'true') return;
  await signIn(appleId);
}

async function main() {
  const mode = args.mode ?? 'resign';
  if (mode === 'status') return emit('result', { appleId: await getSignedInAppleIdAsync() });
  const appleId = args['apple-id'];
  if (!appleId) throw new Error('--apple-id is required');
  if (mode === 'sign-out') {
    await signOutAsync(appleId);
    return emit('result', { ok: true });
  }
  await ensureSignedIn(appleId);
  if (mode === 'sign-in') return emit('result', { ok: true });

  const resign = () =>
    resignIpaAsync({
      ipaPath: args.ipa,
      deviceUdid: args.udid,
      deviceName: args['device-name'] ?? 'iPhone',
      machineName: 'dngo',
      appleId,
      teamId: args['team-id'],
      outputIpaPath: args.output,
      stripExtensions: args['strip-extensions'] === 'true',
      onProgress: (step, detail) => emit('progress', detail ? `${step} ${detail}` : step),
    });

  let result;
  try {
    result = await resign();
  } catch (e) {
    // A saved session can be expired server-side: sign in again once and retry.
    if (!isAuthError(e)) throw e;
    emit('progress', 'authenticating session expired, signing in again');
    await signIn(appleId);
    result = await resign();
  }
  emit('result', {
    resignedIpaPath: result.resignedIpaPath,
    bundleId: result.bundleId,
    profileExpiresAt: result.profileExpiresAt.toISOString(),
    strippedEntitlements: result.strippedEntitlements,
  });
}

main()
  .then(() => process.exit(0))
  .catch((e) => {
    emit('error', { code: e?.code ?? 'UNKNOWN', message: e?.message ?? String(e), details: e?.details });
    process.exit(1);
  });
''';
