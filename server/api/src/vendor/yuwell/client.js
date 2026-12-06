// Client for the Yuwell Singapore SSN interface (SSN Interface Integration Documentation V1, 2026-01-09).
// Interfaces: 1 = query SSN update (encrypted), 2 = submit result (encrypted), 3/4 = unencrypted variants.
import { decrypt, encrypt } from './crypto.js';

export const DEFAULT_URL = 'https://www.anytimesglive.com/hotUpdateHttp/PostHttpServlet';

export class YuwellClient {
  constructor({ url = DEFAULT_URL, encrypted = true, timeoutMs = 20_000, fetchImpl = fetch } = {}) {
    this.url = url;
    this.encrypted = encrypted;
    this.timeoutMs = timeoutMs;
    this.fetch = fetchImpl;
  }

  /** Interface 1/3. Returns { isSuccess, haveNewCode, newKrCode?, detail? }. */
  async querySsn({ krCode, telOrEmail, sn }) {
    const body = { krCode };
    if (telOrEmail) body.telOrEmail = telOrEmail;
    if (sn) body.sn = sn;
    return this.#call(this.encrypted ? 1 : 3, body);
  }

  /** Interface 2/4. Returns { isSuccess }. */
  async submitResult({ updateResult, oldKrCode, newKrCode, detail }) {
    const body = { updateResult: Boolean(updateResult), oldKrCode };
    if (newKrCode) body.newKrCode = newKrCode;
    if (detail) body.detail = String(detail).slice(0, 200);
    return this.#call(this.encrypted ? 2 : 4, body);
  }

  async #call(id, body) {
    let payload;
    if (id === 1 || id === 2) {
      const { key, body: enc } = encrypt(JSON.stringify(body));
      payload = { id, body: enc, key };
    } else {
      payload = { id, body, key: '' };
    }
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), this.timeoutMs);
    let res;
    try {
      res = await this.fetch(this.url, {
        method: 'POST',
        // Same header as the Java demo.
        headers: { 'Content-Type': 'text/html;charset=UTF-8' },
        body: JSON.stringify(payload),
        signal: ctl.signal,
      });
    } finally {
      clearTimeout(timer);
    }
    if (!res.ok) throw new YuwellError(`Yuwell HTTP ${res.status}`, res.status);
    const text = await res.text();
    let json;
    try {
      json = JSON.parse(text);
    } catch {
      throw new YuwellError('Yuwell returned non-JSON (is this server IP whitelisted?)', 502);
    }
    if (id === 1 || id === 2) {
      if (!json.body || !json.key) throw new YuwellError('Yuwell response missing body/key', 502);
      return JSON.parse(decrypt(json.body, json.key));
    }
    return typeof json.body === 'string' ? JSON.parse(json.body) : json.body;
  }
}

export class YuwellError extends Error {
  constructor(message, status = 502) {
    super(message);
    this.status = status;
  }
}
