// Byte-compatible with the Yuwell Java demo (AESTools / Base64Tools in hotUpdateHttpDemo):
//  - Java Cipher.getInstance("AES") = AES/ECB/PKCS5Padding; a fresh random 256-bit key per message.
//  - Android Base64.DEFAULT: standard alphabet, a newline every 76 characters and a trailing newline.
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';

export function base64Android(buf) {
  const s = Buffer.from(buf).toString('base64');
  const lines = s.match(/.{1,76}/g) ?? [''];
  return lines.join('\n') + '\n';
}

export function fromBase64(s) {
  return Buffer.from(String(s).replace(/\s+/g, ''), 'base64');
}

function algorithm(key) {
  if (![16, 24, 32].includes(key.length)) throw new Error(`invalid AES key length ${key.length}`);
  return `aes-${key.length * 8}-ecb`;
}

/** Encrypts a UTF-8 string. Returns { key, body } as Android-style Base64 strings. */
export function encrypt(plaintext, key = randomBytes(32)) {
  const c = createCipheriv(algorithm(key), key, null);
  const data = Buffer.concat([c.update(Buffer.from(plaintext, 'utf8')), c.final()]);
  return { key: base64Android(key), body: base64Android(data) };
}

/** Decrypts { key, body } (Base64 strings, newlines allowed) to a UTF-8 string. */
export function decrypt(body, key) {
  const k = fromBase64(key);
  const d = createDecipheriv(algorithm(k), k, null);
  return Buffer.concat([d.update(fromBase64(body)), d.final()]).toString('utf8');
}
