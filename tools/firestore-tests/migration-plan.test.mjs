import {test} from 'node:test';
import assert from 'node:assert/strict';
import {planBookingMigration} from './migration-plan.mjs';
const legacy = {id: 'legacy', userId: 'donor', status: 'upcoming'};
test('one legacy booking is preserved and receives a lock', () => {
  assert.deepEqual(planBookingMigration({uid: 'donor', appointments: [legacy]}), {
    ready: true, appointmentId: 'legacy', action: 'Preserve appointment and establish its donor lock.'});
});
test('duplicate bookings are reported without selecting one to cancel', () => {
  const input = [legacy, {...legacy, id: 'duplicate'}];
  assert.equal(planBookingMigration({uid: 'donor', appointments: input}).ready, false);
  assert.equal(input.length, 2);
});
test('a stale lock can be cleared for a donor with no upcoming appointment', () => {
  assert.equal(planBookingMigration({uid: 'donor', appointments: [], lock: {appointmentId: 'old'},
    lockTarget: {status: 'cancelled', userId: 'donor'}}).appointmentId, null);
});
test('an active lock belonging to a different donor blocks reconciliation', () => {
  assert.equal(planBookingMigration({uid: 'donor', appointments: [], lock: {appointmentId: 'other'},
    lockTarget: {status: 'upcoming', userId: 'other'}}).ready, false);
});
test('a missing or mismatched slot is reported without overwriting it', () => {
  const appointment = {...legacy, slotId: 'slot', centerId: 'center'};
  assert.equal(planBookingMigration({uid: 'donor', appointments: [appointment]}).ready, false);
  assert.equal(planBookingMigration({uid: 'donor', appointments: [appointment],
    slots: {slot: {appointmentId: 'other', centerId: 'center'}}}).ready, false);
});
