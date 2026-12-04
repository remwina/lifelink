import {initializeApp, applicationDefault, deleteApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
import {getFirestore, FieldValue} from 'firebase-admin/firestore';
import {planBookingMigration} from './migration-plan.mjs';

const [command, ...args] = process.argv.slice(2);
const value = (name) => {const i = args.indexOf(name); return i < 0 ? undefined : args[i + 1];};
const projectId = value('--project');
const apply = args.includes('--apply');
if (!projectId || !['audit', 'migrate-bookings', 'grant-admin'].includes(command)) {
  throw new Error('Usage: node admin.mjs audit|migrate-bookings|grant-admin --project PROJECT [--email EXISTING_EMAIL] [--apply]');
}
if ((process.env.FIREBASE_AUTH_EMULATOR_HOST || process.env.FIRESTORE_EMULATOR_HOST) && !projectId.startsWith('demo-')) {
  throw new Error('Emulator mode requires an explicit demo- project id.');
}
const app = initializeApp({projectId, ...(projectId.startsWith('demo-') ? {} : {credential: applicationDefault()})});
const db = getFirestore();
try {
if (command === 'grant-admin') {
  const email = value('--email');
  if (!email) throw new Error('Provide the existing account email with --email.');
  const user = await getAuth().getUserByEmail(email);
  console.log(JSON.stringify({projectId, uid: user.uid, email: user.email,
    alreadyAdmin: user.customClaims?.admin === true, mode: apply ? 'apply' : 'preview'}, null, 2));
  if (apply) await getAuth().setCustomUserClaims(user.uid, {...user.customClaims, admin: true});
  else console.log('No changes made. Add --apply to grant this exact account the admin role.');
} else {
  const users = await db.collection('users').get();
  let blocked = 0;
  for (const user of users.docs) {
    const report = await db.runTransaction(async (tx) => {
      const freshUser = await tx.get(user.ref);
      if (!freshUser.exists) return {uid: user.id, ready: false, issue: 'Profile was removed during audit.'};
      const appointments = await tx.get(db.collection('appointments')
        .where('userId', '==', user.id).where('status', '==', 'upcoming'));
      const lockRef = user.ref.collection('bookingState').doc('current');
      const lock = await tx.get(lockRef);
      const lockTarget = lock.exists ? await tx.get(db.collection('appointments').doc(lock.data().appointmentId)) : null;
      const slots = {};
      for (const appointment of appointments.docs) {
        const slotId = appointment.data().slotId;
        if (slotId) slots[slotId] = (await tx.get(db.collection('slots').doc(slotId))).data();
      }
      const plan = planBookingMigration({uid: user.id,
        appointments: appointments.docs.map((doc) => ({...doc.data(), id: doc.id})),
        lock: lock.data(), lockTarget: lockTarget?.data(), slots});
      if (apply && command === 'migrate-bookings') {
        tx.update(user.ref, {bookingSchemaVersion: plan.ready ? 1 : 0, updatedAt: FieldValue.serverTimestamp()});
        if (plan.ready && plan.appointmentId) tx.set(lockRef, {appointmentId: plan.appointmentId});
        else if (plan.ready && lock.exists) tx.delete(lockRef);
      }
      return {uid: user.id, ...plan,
        upcomingAppointmentIds: appointments.docs.map((doc) => doc.id)};
    });
    if (!report.ready) blocked++;
    console.log(JSON.stringify(report));
  }
  console.log(JSON.stringify({projectId, users: users.size, needsReview: blocked,
    applied: apply && command === 'migrate-bookings'}));
  if (!apply || command === 'audit') console.log('Preview only. No appointments, profiles or reservations were changed.');
}

} finally {
  await db.terminate();
  await deleteApp(app);
}
