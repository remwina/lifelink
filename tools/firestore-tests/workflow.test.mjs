import {readFile} from 'node:fs/promises';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {fileURLToPath} from 'node:url';
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {initializeTestEnvironment, assertFails} from '@firebase/rules-unit-testing';
import {initializeApp, deleteApp} from 'firebase/app';
import {getAuth, connectAuthEmulator, createUserWithEmailAndPassword,
  signInWithEmailAndPassword, signOut} from 'firebase/auth';
import {getFirestore, connectFirestoreEmulator, doc, setDoc, getDoc, updateDoc,
  writeBatch, serverTimestamp, Timestamp, setLogLevel} from 'firebase/firestore';
import {initializeApp as initializeAdmin, deleteApp as deleteAdmin} from 'firebase-admin/app';
import {getAuth as adminAuth} from 'firebase-admin/auth';
setLogLevel('silent');

test('actual Auth sessions enforce donor/admin roles through registration, booking, cancellation, and completion', async () => {
  const projectId = 'demo-lifelink';
  const env = await initializeTestEnvironment({projectId,
    firestore: {rules: await readFile(new URL('../../firestore.rules', import.meta.url), 'utf8')}});
  const adminApp = initializeAdmin({projectId}, 'workflow-admin');
  const clients = [];
  function client(name) {
    const app = initializeApp({projectId, apiKey: 'fake-api-key', appId: 'demo-app'}, name);
    clients.push(app);
    const auth = getAuth(app);
    connectAuthEmulator(auth, `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}`, {disableWarnings: true});
    const db = getFirestore(app);
    const [host, port] = process.env.FIRESTORE_EMULATOR_HOST.split(':');
    connectFirestoreEmulator(db, host, Number(port));
    return {auth, db};
  }
  try {
    await env.clearFirestore();
    const adminUser = await adminAuth(adminApp).createUser({email: 'workflow-admin@example.com', password: 'test-password-123'});
    await adminAuth(adminApp).setCustomUserClaims(adminUser.uid, {admin: true});
    const admin = client('workflow-admin-client');
    await signInWithEmailAndPassword(admin.auth, 'workflow-admin@example.com', 'test-password-123');
    assert.equal((await admin.auth.currentUser.getIdTokenResult()).claims.admin, true);
    const donor = client('workflow-donor-client');
    const registration = await createUserWithEmailAndPassword(donor.auth, 'workflow-donor@example.com', 'test-password-123');
    const uid = registration.user.uid;
    await setDoc(doc(donor.db, `users/${uid}`), {name: 'Workflow Donor', email: 'workflow-donor@example.com',
      bloodType: 'O+', donationsTotal: 0, livesHelped: 0, bloodGivenL: 0, streakCount: 0,
      daysUntilEligible: 0, nextEligibleDate: '-', remindersEnabled: false, bookingSchemaVersion: 1,
      createdAt: serverTimestamp(), updatedAt: serverTimestamp()});
    await setDoc(doc(admin.db, 'centers/workflow-center'), {name: 'Workflow Center', address: 'Manila', slotStatus: 'open'});
    const future = Timestamp.fromMillis(Date.now() + 2 * 86400000);
    await setDoc(doc(admin.db, 'slots/workflow-slot'), {centerId: 'workflow-center', time: '8:00 AM',
      scheduledAt: future, enabled: true, appointmentId: null});
    async function book(id) {
      const batch = writeBatch(donor.db);
      batch.set(doc(donor.db, `appointments/${id}`), {userId: uid, centerId: 'workflow-center',
        centerName: 'Workflow Center', centerAddress: 'Manila', date: 'Display date', time: '8:00 AM',
        status: 'upcoming', createdAt: serverTimestamp(), slotId: 'workflow-slot', scheduledAt: future,
        questionnaire: {q1: true, q2: true, q3: true, q4: true, q5: true}});
      batch.update(doc(donor.db, 'slots/workflow-slot'), {appointmentId: id});
      batch.set(doc(donor.db, `users/${uid}/bookingState/current`), {appointmentId: id});
      await batch.commit();
    }
    await book('workflow-first');
    const cancellation = writeBatch(donor.db);
    cancellation.update(doc(donor.db, 'appointments/workflow-first'), {status: 'cancelled', cancelledAt: serverTimestamp()});
    cancellation.update(doc(donor.db, 'slots/workflow-slot'), {appointmentId: null});
    cancellation.delete(doc(donor.db, `users/${uid}/bookingState/current`));
    await cancellation.commit();
    await book('workflow-second');
    await assertFails(updateDoc(doc(donor.db, 'appointments/workflow-second'), {status: 'completed', completedAt: serverTimestamp()}));
    // Move the fixture into the past to exercise check-in/completion without waiting two days.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'appointments/workflow-second'), {scheduledAt: Timestamp.fromMillis(0)});
    });
    const completion = writeBatch(admin.db);
    completion.update(doc(admin.db, 'appointments/workflow-second'), {status: 'completed', completedAt: serverTimestamp()});
    completion.update(doc(admin.db, `users/${uid}`), {donationsTotal: 1, livesHelped: 3, bloodGivenL: 0.45});
    completion.set(doc(admin.db, `users/${uid}/donationHistory/workflow-second`), {volumeL: 0.45});
    completion.delete(doc(admin.db, `users/${uid}/bookingState/current`));
    await completion.commit();
    assert.equal((await getDoc(doc(donor.db, `users/${uid}`))).data().donationsTotal, 1);
    assert.equal((await getDoc(doc(donor.db, `users/${uid}/donationHistory/workflow-second`))).data().volumeL, 0.45);
    // Exercise the actual migration command, not only its pure planning policy.
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await setDoc(doc(db, 'users/legacy-donor'), {bookingSchemaVersion: 0});
      await setDoc(doc(db, 'appointments/legacy-booking'), {userId: 'legacy-donor', status: 'upcoming'});
      await setDoc(doc(db, 'users/duplicate-donor'), {bookingSchemaVersion: 0});
      await setDoc(doc(db, 'appointments/duplicate-one'), {userId: 'duplicate-donor', status: 'upcoming'});
      await setDoc(doc(db, 'appointments/duplicate-two'), {userId: 'duplicate-donor', status: 'upcoming'});
    });
    const runTool = promisify(execFile);
    const toolPath = fileURLToPath(new URL('./admin.mjs', import.meta.url));
    await runTool(process.execPath, [toolPath, 'migrate-bookings', '--project', projectId], {timeout: 30000});
    assert.equal((await getDoc(doc(admin.db, 'users/legacy-donor'))).data().bookingSchemaVersion, 0);
    const applied = await runTool(process.execPath, [toolPath, 'migrate-bookings', '--project', projectId, '--apply'], {timeout: 30000});
    assert.match(applied.stdout, /Multiple upcoming appointments/);
    assert.equal((await getDoc(doc(admin.db, 'users/legacy-donor'))).data().bookingSchemaVersion, 1);
    assert.equal((await getDoc(doc(admin.db, 'users/legacy-donor/bookingState/current'))).data().appointmentId, 'legacy-booking');
    assert.equal((await getDoc(doc(admin.db, 'users/duplicate-donor'))).data().bookingSchemaVersion, 0);
    assert.equal((await getDoc(doc(admin.db, 'appointments/duplicate-one'))).data().status, 'upcoming');
    await signOut(donor.auth);
    await assertFails(getDoc(doc(donor.db, `users/${uid}`)));
  } finally {
    await Promise.all(clients.map(deleteApp));
    await deleteAdmin(adminApp);
    await env.cleanup();
  }
});
