// Pure reconciliation policy shared by the admin tool and its regression tests.
export function planBookingMigration({uid, appointments, lock, lockTarget, slots = {}}) {
  const upcoming = appointments.filter((item) => item.status === 'upcoming');
  if (upcoming.some((item) => item.userId !== uid)) {
    return {ready: false, issue: 'Appointment ownership does not match the donor.'};
  }
  if (upcoming.length > 1) {
    return {ready: false, issue: 'Multiple upcoming appointments require administrator review.'};
  }
  const appointment = upcoming[0];
  if (lock && lockTarget?.status === 'upcoming' &&
      (lockTarget.userId !== uid || lock.appointmentId !== appointment?.id)) {
    return {ready: false, issue: 'The existing booking lock points to another active appointment.'};
  }
  if (appointment?.slotId) {
    const slot = slots[appointment.slotId];
    if (!slot || slot.appointmentId !== appointment.id || slot.centerId !== appointment.centerId ||
        slot.scheduledAt?.toMillis() !== appointment.scheduledAt?.toMillis()) {
      return {ready: false, issue: 'The slot reservation is inconsistent; review it before migration.'};
    }
  }
  return {ready: true, appointmentId: appointment?.id ?? null,
    action: appointment ? 'Preserve appointment and establish its donor lock.' : 'Enable booking and clear any stale lock.'};
}
