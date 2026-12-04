// This helper is deliberately fixed to localhost and a demo project.
import {initializeApp, deleteApp} from 'firebase-admin/app';
import {getAuth} from 'firebase-admin/auth';
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9099';
process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080';
const app = initializeApp({projectId: 'demo-lifelink'});
try {
  const auth = getAuth(app);
  const email = 'local-admin@example.com';
  let user;
  try { user = await auth.getUserByEmail(email); }
  catch (error) {
    if (error.code !== 'auth/user-not-found') throw error;
    user = await auth.createUser({email, password: 'LocalDemo123!', displayName: 'Local Administrator'});
  }
  await auth.setCustomUserClaims(user.uid, {...user.customClaims, admin: true});
  console.log('Local emulator administrator is ready: local-admin@example.com / LocalDemo123!');
  console.log('These credentials belong only to the local demo-lifelink Auth emulator.');
} finally { await deleteApp(app); }
