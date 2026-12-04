import { readFile } from 'node:fs/promises';
import { before, after, beforeEach, test } from 'node:test';
import assert from 'node:assert/strict';
import { initializeTestEnvironment, assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import { doc, setDoc, getDoc, getDocs, collection, updateDoc, writeBatch,
  runTransaction, serverTimestamp, Timestamp, setLogLevel } from 'firebase/firestore';

setLogLevel('silent');
let env;
const future = Timestamp.fromMillis(Date.now() + 2 * 86400000);
const profile = (uid) => ({name: 'Donor', email: `${uid}@example.com`, bloodType: 'O+',
  bookingSchemaVersion: 1, donationsTotal: 0, livesHelped: 0, bloodGivenL: 0, streakCount: 0,
  daysUntilEligible: 0, nextEligibleDate: '-', remindersEnabled: false,
  createdAt: serverTimestamp(), updatedAt: serverTimestamp()});
const dbFor = (uid, claims = {}) => env.authenticatedContext(uid, {email: `${uid}@example.com`, ...claims}).firestore();
const dataFor = (uid, slotId = 'slot') => ({userId: uid, centerId: 'center',
  centerName: 'Center', centerAddress: 'Manila', date: 'Dec 5, 2026', time: '8:00 AM',
  status: 'upcoming', createdAt: serverTimestamp(), slotId, scheduledAt: future,
  questionnaire: {q1: true, q2: true, q3: true, q4: true, q5: true}});

before(async () => {
  env = await initializeTestEnvironment({projectId: 'demo-lifelink',
    firestore: {rules: await readFile(new URL('../../firestore.rules', import.meta.url), 'utf8')}});
});
after(async () => { await env?.cleanup(); });
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, 'centers/center'), {name: 'Center', address: 'Manila', slotStatus: 'open'});
    await setDoc(doc(db, 'users/donor'), profile('donor'));
    await setDoc(doc(db, 'users/other'), profile('other'));
    for (const id of ['slot', 'second']) {
      await setDoc(doc(db, `slots/${id}`), {centerId: 'center', scheduledAt: future,
        time: '8:00 AM', enabled: true, appointmentId: null});
    }
  });
});

function reserve(db, uid, id, slotId = 'slot', overrides = {}) {
  const batch = writeBatch(db);
  batch.set(doc(db, `appointments/${id}`), {...dataFor(uid, slotId), ...overrides});
  batch.update(doc(db, `slots/${slotId}`), {appointmentId: id});
  batch.set(doc(db, `users/${uid}/bookingState/current`), {appointmentId: id});
  return batch.commit();
}
function cancel(db, uid, id, slotId = 'slot', overrides = {}) {
  const batch = writeBatch(db);
  batch.update(doc(db, `appointments/${id}`), {status: 'cancelled', cancelledAt: serverTimestamp(), ...overrides});
  batch.update(doc(db, `slots/${slotId}`), {appointmentId: null});
  batch.delete(doc(db, `users/${uid}/bookingState/current`));
  return batch.commit();
}

test('registration creates only a zero-progress profile', async () => {
  const db = dbFor('new');
  await assertFails(setDoc(doc(db, 'users/new'), {...profile('new'), donationsTotal: 10}));
  await assertSucceeds(setDoc(doc(db, 'users/new'), profile('new')));
  await assertFails(updateDoc(doc(db, 'users/new'), {donationsTotal: 100}));
  await assertFails(updateDoc(doc(db, 'users/new'), {admin: true}));
  await assertSucceeds(updateDoc(doc(db, 'users/new'), {remindersEnabled: true, updatedAt: serverTimestamp()}));
});

test('admin privilege comes from a custom claim, never the email', async () => {
  const impostor = env.authenticatedContext('impostor', {email: 'admin@lifelink.app', email_verified: true}).firestore();
  await assertFails(setDoc(doc(impostor, 'bloodSupply/O+'), {type: 'O+', percentage: 50}));
  await assertSucceeds(setDoc(doc(dbFor('admin', {admin: true}), 'bloodSupply/O+'), {type: 'O+', percentage: 50}));
});

test('donors cannot seed inventory, slots or donation history', async () => {
  const db = dbFor('donor');
  await assertFails(setDoc(doc(db, 'centers/fake'), {name: 'Fake'}));
  await assertFails(setDoc(doc(db, 'slots/fake'), {enabled: true}));
  await assertFails(setDoc(doc(db, 'users/donor/donationHistory/fake'), {volumeL: 1}));
  await assertFails(updateDoc(doc(db, 'users/other'), {name: 'Changed'}));
  await assertFails(getDoc(doc(db, 'users/other')));
  await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), 'slots/slot')));
});

test('booking, reservation and donor lock must be written together', async () => {
  const db = dbFor('donor');
  await assertFails(setDoc(doc(db, 'appointments/incomplete'), dataFor('donor')));
  await assertFails(updateDoc(doc(db, 'slots/slot'), {appointmentId: 'fake'}));
  await assertSucceeds(reserve(db, 'donor', 'booking'));
  await assertSucceeds(getDoc(doc(db, 'appointments/booking')));
  await assertFails(getDoc(doc(dbFor('other'), 'appointments/booking')));
  await assertFails(getDocs(collection(dbFor('other'), 'appointments')));
});

test('a slot cannot be stolen and a donor cannot reserve twice', async () => {
  await reserve(dbFor('donor'), 'donor', 'first');
  await assertFails(reserve(dbFor('other'), 'other', 'stolen'));
  await assertFails(reserve(dbFor('donor'), 'donor', 'second', 'second'));
});

test('screening, time, center details and eligibility are enforced by rules', async () => {
  const db = dbFor('donor');
  await assertFails(reserve(db, 'donor', 'bad', 'slot', {questionnaire: {q1: true}}));
  await assertFails(reserve(db, 'donor', 'bad', 'slot', {centerName: 'Fake'}));
  await assertFails(reserve(db, 'donor', 'bad', 'slot', {scheduledAt: Timestamp.fromMillis(0)}));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await updateDoc(doc(ctx.firestore(), 'users/donor'), {nextEligibleAt: Timestamp.fromMillis(future.toMillis() + 1000)});
  });
  await assertFails(reserve(db, 'donor', 'bad'));
});

test('cancellation releases the reservation; ownership fields cannot be changed', async () => {
  const db = dbFor('donor');
  await reserve(db, 'donor', 'booking');
  await assertFails(updateDoc(doc(db, 'appointments/booking'), {status: 'cancelled', cancelledAt: serverTimestamp()}));
  await assertFails(cancel(dbFor('other'), 'donor', 'booking'));
  await assertFails(cancel(db, 'donor', 'booking', 'slot', {userId: 'other'}));
  await assertSucceeds(cancel(db, 'donor', 'booking'));
  await assertSucceeds(reserve(dbFor('other'), 'other', 'replacement'));
});

test('donors cannot complete appointments; admins cannot complete future or completed bookings', async () => {
  const donor = dbFor('donor');
  const admin = dbFor('admin', {admin: true});
  await reserve(donor, 'donor', 'booking');
  await assertFails(updateDoc(doc(donor, 'appointments/booking'), {status: 'completed', completedAt: serverTimestamp()}));
  await assertFails(updateDoc(doc(admin, 'appointments/booking'), {status: 'completed', completedAt: serverTimestamp()}));
  await env.withSecurityRulesDisabled(async (ctx) => {
    await updateDoc(doc(ctx.firestore(), 'appointments/booking'), {scheduledAt: Timestamp.fromMillis(0)});
  });
  const batch = writeBatch(admin);
  batch.update(doc(admin, 'appointments/booking'), {status: 'completed', completedAt: serverTimestamp()});
  batch.update(doc(admin, 'users/donor'), {donationsTotal: 1, livesHelped: 3});
  batch.set(doc(admin, 'users/donor/donationHistory/booking'), {volumeL: 0.45});
  batch.delete(doc(admin, 'users/donor/bookingState/current'));
  await assertSucceeds(batch.commit());
  await assertFails(updateDoc(doc(admin, 'appointments/booking'), {status: 'completed', completedAt: serverTimestamp()}));
});

test('feedback validates ownership and size; only admins can read submissions', async () => {
  const db = dbFor('donor');
  const data = {userId: 'donor', category: 'Bug Report', subject: 'Booking bug', message: 'Details here', createdAt: serverTimestamp()};
  await assertFails(setDoc(doc(db, 'feedback/invalid'), {...data, userId: 'other'}));
  await assertFails(setDoc(doc(db, 'feedback/invalid'), {...data, message: 'x'.repeat(5001)}));
  await assertSucceeds(setDoc(doc(db, 'feedback/valid'), data));
  await assertFails(getDoc(doc(db, 'feedback/valid')));
  await assertSucceeds(getDoc(doc(dbFor('admin', {admin: true}), 'feedback/valid')));
});

test('competing transactions can reserve a slot only once', async () => {
  async function claim(uid) {
    const db = dbFor(uid);
    return runTransaction(db, async (tx) => {
      const slot = doc(db, 'slots/slot');
      const lock = doc(db, `users/${uid}/bookingState/current`);
      const current = await tx.get(slot);
      await tx.get(lock);
      if (current.data().appointmentId !== null) throw new Error('Slot occupied');
      tx.set(doc(db, `appointments/${uid}`), dataFor(uid));
      tx.update(slot, {appointmentId: uid});
      tx.set(lock, {appointmentId: uid});
    });
  }
  const results = await Promise.allSettled([claim('donor'), claim('other')]);
  assert.equal(results.filter((r) => r.status === 'fulfilled').length, 1);
});


test('legacy profiles cannot create more bookings until reconciled', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await updateDoc(doc(ctx.firestore(), 'users/donor'), {bookingSchemaVersion: 0});
  });
  await assertFails(reserve(dbFor('donor'), 'donor', 'blocked-legacy'));
  await assertFails(updateDoc(doc(dbFor('donor'), 'users/donor'), {bookingSchemaVersion: 1}));
  await assertSucceeds(updateDoc(doc(dbFor('admin', {admin: true}), 'users/donor'), {bookingSchemaVersion: 1}));
  await assertSucceeds(reserve(dbFor('donor'), 'donor', 'reconciled'));
});
