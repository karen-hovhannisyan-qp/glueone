// Push notifications through Firebase Cloud Messaging HTTP v1 (Android directly, iPhone through APNs via Firebase).
// Needs FCM_PROJECT_ID and the service account (GOOGLE_SERVICE_ACCOUNT_FILE) with the Firebase Messaging role.
export function createPush({ auth, projectId }, db, log = console, fetchImpl = fetch) {
  const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
  const sent = []; // last messages, for tests and local development

  async function sendOne(token, msg) {
    const res = await fetchImpl(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
      method: 'POST',
      headers: { Authorization: `Bearer ${await auth.token(SCOPE)}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        message: {
          token,
          notification: { title: msg.title, body: msg.body },
          data: Object.fromEntries(Object.entries(msg.data || {}).map(([k, v]) => [k, String(v)])),
          android: { priority: 'high', notification: { channel_id: msg.urgent ? 'cgm_urgent' : 'cgm_alerts', sound: 'default' } },
          apns: {
            headers: { 'apns-priority': '10' },
            payload: { aps: { sound: 'default', 'interruption-level': msg.urgent ? 'time-sensitive' : 'active' } },
          },
        },
      }),
    });
    if (res.ok) return true;
    const text = await res.text();
    if (res.status === 404 || /UNREGISTERED|INVALID_ARGUMENT/.test(text)) {
      await db.query('delete from devices where push_token = $1', [token]);
      return false;
    }
    throw new Error(`FCM ${res.status}: ${text}`);
  }

  return {
    sent,
    /** Sends to every registered device of the user. Returns the number of devices reached. */
    async sendToUser(userId, msg) {
      sent.push({ userId, ...msg });
      if (sent.length > 100) sent.shift();
      const { rows } = await db.query('select push_token from devices where user_id = $1', [userId]);
      if (!auth || !projectId) {
        log.info?.({ userId, title: msg.title, devices: rows.length }, 'push (FCM not configured, not sent)');
        return 0;
      }
      let n = 0;
      for (const r of rows) {
        try {
          if (await sendOne(r.push_token, msg)) n++;
        } catch (e) {
          log.warn?.({ err: e.message }, 'push failed');
        }
      }
      return n;
    },
  };
}
