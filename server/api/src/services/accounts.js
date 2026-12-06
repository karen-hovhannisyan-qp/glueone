// Deleting an account and everything stored about the person. Used by the app (the person deletes their own
// account), the public web page (same endpoint, after signing in there) and the portal (an administrator acts on a
// deletion request received by email). Required by App Store guideline 5.1.1(v) and Google Play's account deletion
// policy.
export async function deleteAccount(db, userId) {
  await db.tx(async (tx) => {
    // Sensor stock rows stay (inventory), but no longer point at the person.
    await tx.query(
      'update sensors set user_id = null, assigned_user_id = null, ssn = null, notes = null where user_id = $1 or assigned_user_id = $1',
      [userId],
    );
    await tx.query('update ssn_log set user_id = null where user_id = $1', [userId]);
    // Cascades: sessions, devices, password resets, readings, journal, shares (both directions), sensor key backups,
    // subscriptions, clinic memberships, alert events.
    await tx.query('delete from users where id = $1', [userId]);
  });
}
