import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { test } from 'node:test';

import { base64Android, decrypt, encrypt } from '../src/vendor/yuwell/crypto.js';
import { YuwellClient } from '../src/vendor/yuwell/client.js';

// Produced by the Yuwell Java demo itself (AESTools.format + Base64Tools.format, hotUpdateHttpDemo).
const JAVA_VECTOR = {
  key: 'zU+gsGd7qrLLVAmGG9UVLHhJEKPNHJhbmMIjLxUwFuE=\n',
  body:
    'cewvUnYakolUtohCiVl5w9iJ31yPi2oGlOta4Ba3nbASo1b6ZVdoJa8OWTY1+oRI/ePkLTUA5NwR\n' +
    'kWm/K4QHK+5uLLO/lzEO74Fa8ENOYbm9eD12eLXJGnhV3bwmmakQ\n',
  plain: '{"krCode":"23C3147590030124000J3","telOrEmail":"111@qq.com","sn":"AnytimeXXXXXXXXXX"}',
};

test('decrypts a message encrypted by the Yuwell Java demo', () => {
  assert.equal(decrypt(JAVA_VECTOR.body, JAVA_VECTOR.key), JAVA_VECTOR.plain);
});

test('encrypts with the same key to the same Android-style Base64 as Java', () => {
  const key = Buffer.from(JAVA_VECTOR.key.trim(), 'base64');
  const out = encrypt(JAVA_VECTOR.plain, key);
  assert.equal(out.body, JAVA_VECTOR.body);
  assert.equal(out.key, JAVA_VECTOR.key);
});

test('Android Base64 wraps at 76 chars with a trailing newline', () => {
  const s = base64Android(Buffer.alloc(100, 7));
  const lines = s.split('\n');
  assert.equal(lines[0].length, 76);
  assert.equal(s.endsWith('\n'), true);
});

/** Fake Yuwell endpoint speaking the encrypted protocol (interfaces 1 and 2). */
function fakeYuwell(handler) {
  const seen = [];
  const server = createServer(async (req, res) => {
    let raw = '';
    for await (const c of req) raw += c;
    const msg = JSON.parse(raw);
    const inner = JSON.parse(decrypt(msg.body, msg.key));
    seen.push({ id: msg.id, inner, contentType: req.headers['content-type'] });
    const reply = encrypt(JSON.stringify(handler(msg.id, inner)));
    res.end(JSON.stringify({ id: msg.id, body: reply.body, key: reply.key }));
  });
  return { server, seen };
}

async function listen(server) {
  await new Promise((r) => server.listen(0, r));
  return `http://127.0.0.1:${server.address().port}`;
}

test('YuwellClient speaks the encrypted protocol (interfaces 1 and 2)', async () => {
  const yw = fakeYuwell((id, inner) => (id === 1 ? { isSuccess: true, haveNewCode: inner.krCode === '23C3147590030124000J3', newKrCode: '00C3117390074118410I5' } : { isSuccess: true }));
  const url = await listen(yw.server);
  try {
    const c = new YuwellClient({ url });
    assert.deepEqual(await c.querySsn({ krCode: '23C3147590030124000J3', telOrEmail: 'a@b.c', sn: 'Anytime5221041971' }), { isSuccess: true, haveNewCode: true, newKrCode: '00C3117390074118410I5' });
    assert.deepEqual(yw.seen[0].inner, { krCode: '23C3147590030124000J3', telOrEmail: 'a@b.c', sn: 'Anytime5221041971' });
    assert.equal(yw.seen[0].contentType, 'text/html;charset=UTF-8');
    assert.deepEqual(await c.submitResult({ updateResult: true, oldKrCode: '23C3147590030124000J3', newKrCode: '00C3117390074118410I5' }), { isSuccess: true });
    assert.equal(yw.seen[1].id, 2);
  } finally {
    yw.server.close();
  }
});

test('non-JSON from Yuwell (e.g. IP not whitelisted) becomes a clear error', async () => {
  const yw = createServer((req, res) => res.end('<html>Forbidden</html>'));
  const url = await listen(yw);
  try {
    await assert.rejects(new YuwellClient({ url }).querySsn({ krCode: '23C3147590030124000J3' }), /whitelisted/);
  } finally {
    yw.close();
  }
});
