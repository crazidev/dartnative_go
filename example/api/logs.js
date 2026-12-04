// Vercel serverless endpoint: POST/GET/DELETE /api/logs
import { createLogsStore, handleLogsRequest } from '../logs/store.mjs';

const store = createLogsStore();

export default async function handler(req, res) {
  // Vercel Node handlers expose req.url as path + query only.
  const host = req.headers.host || 'localhost';
  const proto = req.headers['x-forwarded-proto'] || 'https';
  const url = new URL(req.url || '/api/logs', `${proto}://${host}`);
  // Normalize: some gateways pass only `/logs` query under a rewrite.
  if (!url.pathname.endsWith('/api/logs')) {
    url.pathname = '/api/logs';
  }
  await handleLogsRequest(req, res, store, { url });
}
