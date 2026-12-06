// Passwords, session tokens, TOTP and the sensor-key secretbox. Only node:crypto, no native add-ons.
import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, randomInt, scrypt, timingSafeEqual } from 'node:crypto';
import { promisify } from 'node:util';

const scryptAsync = promisify(scrypt);
const SCRYPT = { N: 1 << 15, r: 8, p: 1, maxmem: 64 * 1024 * 1024 };

export async function hashPassword(password) {
  const salt = randomBytes(16);
  const hash = await scryptAsync(String(password).normalize('NFKC'), salt, 64, SCRYPT);
  return `scrypt$${SCRYPT.N}$${SCRYPT.r}$${SCRYPT.p}$${salt.toString('base64')}$${hash.toString('base64')}`;
}

export async function verifyPassword(password, stored) {
  const parts = String(stored || '').split('$');
  if (parts.length !== 6 || parts[0] !== 'scrypt') return false;
  const [, N, r, p, saltB64, hashB64] = parts;
  const expected = Buffer.from(hashB64, 'base64');
  const actual = await scryptAsync(String(password).normalize('NFKC'), Buffer.from(saltB64, 'base64'), expected.length, {
    N: Number(N), r: Number(r), p: Number(p), maxmem: 64 * 1024 * 1024,
  });
  return actual.length === expected.length && timingSafeEqual(actual, expected);
}

// A fixed hash to compare against when the email doesn't exist, so timing doesn't reveal accounts.
let dummyHash;
export async function dummyVerify(password) {
  dummyHash ??= await hashPassword('dummy-password-for-timing');
  await verifyPassword(password, dummyHash);
  return false;
}

// The most common 8+ character passwords from public breach lists, plus patterns people type to pass a length rule.
const COMMON_PASSWORDS = new Set([
  '12345678', '123456789', '1234567890', '12345678910', '987654321', '1234567891', '123123123', '111111111', '11111111',
  '00000000', '000000000', '88888888', '87654321', '12341234', '12344321', '1q2w3e4r', '1q2w3e4r5t', 'qwertyui', 'qwerty123',
  'qwerty1234', 'qwertyuiop', 'asdfghjkl', 'asdfgh123', 'zxcvbnm123', 'password', 'password1', 'password12', 'password123',
  'passw0rd', 'p@ssw0rd', 'p@ssword', 'password!', 'password1!', 'iloveyou', 'iloveyou1', 'sunshine', 'princess', 'football',
  'baseball', 'superman', 'trustno1', 'welcome1', 'welcome123', 'letmein1', 'whatever', 'computer', 'internet', 'michael1',
  'jennifer', 'charlie1', 'abcd1234', 'abc12345', 'abcdefgh', 'abcdefg1', 'a1b2c3d4', 'aa123456', 'admin123', 'admin1234',
  'administrator', 'changeme', 'changeme1', 'starwars', 'pokemon1', 'dragon123', 'master123', 'monkey123', 'shadow123',
  'liverpool', 'arsenal1', 'chelsea1', 'barcelona', 'realmadrid', 'samsung1', 'iphone123', 'android1', 'google123',
  'facebook1', 'instagram', 'whatsapp', 'mohammed', 'mohammed1', 'mohammad', 'muhammad', 'ahmed123', 'ali12345', 'baghdad1',
  'iraq1234', 'kurdistan', 'erbil123', 'glu-one1', 'gluone123', 'diabetes', 'diabetes1', 'glucose1', 'demo-password',
]);

export function passwordProblem(password, email = '') {
  const p = String(password || '');
  if (p.length < 8) return 'password_too_short';
  if (p.length > 200) return 'password_too_long';
  const lower = p.toLowerCase();
  if (COMMON_PASSWORDS.has(lower) || /^(.)\1{7,}$/.test(lower) || /^(?:0?1234567|1234567)\d*$/.test(lower)) return 'password_too_common';
  const local = String(email || '').toLowerCase().split('@')[0];
  if (local.length >= 4 && lower.includes(local)) return 'password_too_common';
  return null;
}

export function newToken() {
  return randomBytes(32).toString('base64url');
}

export function sha256(s) {
  return createHash('sha256').update(s).digest();
}

/** 6-digit numeric code for email password resets. */
export function newNumericCode() {
  return String(randomInt(0, 1_000_000)).padStart(6, '0');
}

const INVITE_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
/** 8-character invite code without look-alike characters (no 0/O, 1/I/L). */
export function newInviteCode() {
  let s = '';
  for (let i = 0; i < 8; i++) s += INVITE_ALPHABET[randomInt(0, INVITE_ALPHABET.length)];
  return s;
}

export function normalizeInviteCode(code) {
  return String(code || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
}

// ---------------------------------------------------------------- TOTP (RFC 6238, SHA-1, 30 s, 6 digits)

const B32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

export function base32Encode(buf) {
  let bits = 0, value = 0, out = '';
  for (const byte of buf) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out += B32[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
  }
  if (bits > 0) out += B32[(value << (5 - bits)) & 31];
  return out;
}

export function base32Decode(s) {
  const clean = String(s).toUpperCase().replace(/[^A-Z2-7]/g, '');
  let bits = 0, value = 0;
  const out = [];
  for (const ch of clean) {
    value = (value << 5) | B32.indexOf(ch);
    bits += 5;
    if (bits >= 8) {
      out.push((value >>> (bits - 8)) & 255);
      bits -= 8;
    }
  }
  return Buffer.from(out);
}

export function newTotpSecret() {
  return base32Encode(randomBytes(20));
}

export function totpCode(secret, timeMs = Date.now(), step = 30) {
  const counter = Math.floor(timeMs / 1000 / step);
  const msg = Buffer.alloc(8);
  msg.writeBigUInt64BE(BigInt(counter));
  const h = createHmac('sha1', base32Decode(secret)).update(msg).digest();
  const off = h[h.length - 1] & 15;
  const bin = ((h[off] & 0x7f) << 24) | (h[off + 1] << 16) | (h[off + 2] << 8) | h[off + 3];
  return String(bin % 1_000_000).padStart(6, '0');
}

/**
 * Checks a 6-digit code against the current 30-second step and its two neighbours. Returns the step counter the
 * code matched (a number), or false. Callers remember the counter so a code can't be used twice.
 */
export function verifyTotp(secret, code, timeMs = Date.now(), lastCounter = null) {
  const c = String(code || '').replace(/\s/g, '');
  if (!/^\d{6}$/.test(c)) return false;
  for (const w of [-1, 0, 1]) {
    const t = timeMs + w * 30_000;
    const counter = Math.floor(t / 1000 / 30);
    if (lastCounter != null && counter <= Number(lastCounter)) continue;
    const expected = Buffer.from(totpCode(secret, t));
    if (timingSafeEqual(expected, Buffer.from(c))) return counter;
  }
  return false;
}

export function totpUri(secret, email, issuer = 'Glu-One') {
  return `otpauth://totp/${encodeURIComponent(issuer)}:${encodeURIComponent(email)}?secret=${secret}&issuer=${encodeURIComponent(issuer)}&algorithm=SHA1&digits=6&period=30`;
}

// ---------------------------------------------------------------- Secretbox for sensor keys (AES-256-GCM)

export function createSecretbox(base64Key) {
  const key = Buffer.from(base64Key || '', 'base64');
  if (key.length !== 32) throw new Error('SENSOR_KEY_SECRET must be 32 bytes (base64)');
  return {
    /** Returns version byte | 12-byte IV | 16-byte tag | ciphertext. `aad` binds the blob to its owner. */
    seal(plaintext, aad) {
      const iv = randomBytes(12);
      const c = createCipheriv('aes-256-gcm', key, iv);
      c.setAAD(Buffer.from(aad));
      const ct = Buffer.concat([c.update(Buffer.from(plaintext)), c.final()]);
      return Buffer.concat([Buffer.from([1]), iv, c.getAuthTag(), ct]);
    },
    open(blob, aad) {
      if (blob[0] !== 1) throw new Error('unknown secretbox version');
      const iv = blob.subarray(1, 13), tag = blob.subarray(13, 29), ct = blob.subarray(29);
      const d = createDecipheriv('aes-256-gcm', key, iv);
      d.setAAD(Buffer.from(aad));
      d.setAuthTag(tag);
      return Buffer.concat([d.update(ct), d.final()]).toString('utf8');
    },
  };
}

// ---------------------------------------------------------------- Authenticator secrets at rest
// Stored encrypted with the same secretbox as sensor keys, bound to the account, so a copy of the database alone
// doesn't give an attacker working authenticator codes for the portal.

export function sealTotpSecret(secretbox, secret, userId) {
  return 'enc:' + secretbox.seal(secret, `totp:${userId}`).toString('base64');
}

export function openTotpSecret(secretbox, stored, userId) {
  if (!stored) return null;
  if (!stored.startsWith('enc:')) return stored; // plain value from before encryption (dev databases)
  return secretbox.open(Buffer.from(stored.slice(4), 'base64'), `totp:${userId}`);
}
