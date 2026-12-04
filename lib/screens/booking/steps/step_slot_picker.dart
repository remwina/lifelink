import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import '../../../core/theme.dart';
import '../../../core/theme_extensions.dart';
import '../../../models/booking.dart';
import '../../../models/donation_center.dart';
import '../../../providers/app_provider.dart';
import '../widgets/booking_progress.dart';

class SlotPickerStep extends StatelessWidget {
  const SlotPickerStep({super.key});

  @override
  Widget build(BuildContext context) {
    final selectedCenter = context.select((AppProvider p) => p.selectedCenter);
    final centers = context.select((AppProvider p) => p.centers);
    final selectedDateIndex = context.select(
      (AppProvider p) => p.selectedDateIndex,
    );
    final selectedSlot = context.select((AppProvider p) => p.selectedSlot);
    final provider = context.read<AppProvider>();
    final slots = context.select((AppProvider p) => p.slotsForSelectedDate);
    final slotsLoading = context.select((AppProvider p) => p.slotsLoading);
    final slotsError = context.select((AppProvider p) => p.slotsError);
    final centersLoading = context.select((AppProvider p) => p.centersLoading);
    final centersError = context.select((AppProvider p) => p.centersError);
    final dataReady = context.select((AppProvider p) => p.bookingDataReady);
    final nextAppointment = context.select(
      (AppProvider p) => p.nextAppointment,
    );
    final dateLabels = context.select((AppProvider p) => p.bookingDateLabels);

    // Ensure a center is always selected in the provider — sync the fallback
    // on the next frame so we don't call setState during build.
    if (selectedCenter == null && centers.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) provider.selectCenter(centers.first);
      });
    }

    final center =
        selectedCenter ?? (centers.isNotEmpty ? centers.first : null);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Book Appointment',
          style: GoogleFonts.dmSerifDisplay(
            fontSize: 20,
            color: context.colorTextPrimary,
          ),
        ),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxWidth = constraints.maxWidth > 700
                ? 700.0
                : constraints.maxWidth;

            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Column(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const BookingProgress(step: 0),
                            if (nextAppointment != null) ...[
                              const SizedBox(height: 12),
                              const Text(
                                'You already have an upcoming appointment. Cancel it before booking another.',
                              ),
                              TextButton(
                                onPressed: () => provider.setIndex(4),
                                child: const Text('View appointments'),
                              ),
                            ],
                            const SizedBox(height: 20),

                            // Center selector
                            Text(
                              'Donation Center',
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: context.colorTextSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (center != null)
                              _CenterSelector(
                                selected: center,
                                onTap: centers.length > 1
                                    ? () => _showCenterPicker(
                                        context,
                                        centers,
                                        provider.selectCenter,
                                      )
                                    : null,
                              )
                            else
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    centersLoading
                                        ? 'Loading centers...'
                                        : centersError ??
                                              'No donation centers are available yet.',
                                  ),
                                  if (!centersLoading)
                                    TextButton(
                                      onPressed: provider.retrySession,
                                      child: const Text('Retry centers'),
                                    ),
                                ],
                              ),
                            const SizedBox(height: 20),

                            // Date picker
                            Text(
                              'Select Date',
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: context.colorTextSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            DatePickerWidget(
                              dates: dateLabels,
                              selectedIndex: selectedDateIndex,
                              onSelect: provider.selectDate,
                            ),
                            const SizedBox(height: 20),

                            // Time slots
                            Text(
                              'Select Time',
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: context.colorTextSecondary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (slotsLoading)
                              const Center(child: CircularProgressIndicator())
                            else if (slotsError != null)
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(slotsError),
                                  TextButton(
                                    onPressed: provider.retrySlots,
                                    child: const Text('Retry times'),
                                  ),
                                ],
                              )
                            else if (slots.isEmpty)
                              const Text(
                                'No times have been published for this date. Try another date or center.',
                              )
                            else if (center?.slotStatus == SlotStatus.full)
                              const Text(
                                'This center is not accepting bookings.',
                              )
                            else
                              _SlotGrid(
                                slots: slots,
                                selected: selectedSlot,
                                onSelect: provider.selectSlot,
                              ),
                          ],
                        ),
                      ),
                    ),
                    _BottomBar(
                      enabled:
                          dataReady &&
                          nextAppointment == null &&
                          selectedSlot != null &&
                          !slotsLoading &&
                          slotsError == null &&
                          center?.slotStatus != SlotStatus.full,
                      onNext: provider.advanceBooking,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

void _showCenterPicker(
  BuildContext context,
  List<DonationCenter> centers,
  void Function(DonationCenter) onSelect,
) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Select Donation Center',
                style: GoogleFonts.dmSerifDisplay(
                  fontSize: 18,
                  color: context.colorTextPrimary,
                ),
              ),
              const SizedBox(height: 12),
              ...centers.map(
                (c) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: context.colorPrimaryLight,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.local_hospital_rounded,
                      color: AppColors.primary,
                      size: 18,
                    ),
                  ),
                  title: Text(
                    c.name,
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.colorTextPrimary,
                    ),
                  ),
                  subtitle: Text(
                    '${c.address} · ${c.hours}',
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: context.colorTextSecondary,
                    ),
                  ),
                  onTap: () {
                    onSelect(c);
                    Navigator.of(ctx).pop();
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _CenterSelector extends StatelessWidget {
  final DonationCenter selected;
  final VoidCallback? onTap;

  const _CenterSelector({required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: context.colorSurface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.primary, width: 1.5),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: context.colorPrimaryLight,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(
                Icons.local_hospital_rounded,
                color: AppColors.primary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    selected.name,
                    style: GoogleFonts.dmSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.colorTextPrimary,
                    ),
                  ),
                  Text(
                    '${selected.address} · ${selected.hours}',
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: context.colorTextSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: onTap != null
                  ? context.colorTextMuted
                  : context.colorBorder,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class DatePickerWidget extends StatelessWidget {
  final List<String> dates;
  final int selectedIndex;
  final void Function(int) onSelect;

  const DatePickerWidget({
    super.key,
    required this.dates,
    required this.selectedIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 68,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: dates.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final selected = i == selectedIndex;
          final parts = dates[i].split(', ');
          return GestureDetector(
            onTap: () => onSelect(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: selected ? AppColors.primary : context.colorSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected ? AppColors.primary : context.colorBorder,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    parts[0],
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: selected
                          ? Colors.white.withValues(alpha: 0.85)
                          : context.colorTextMuted,
                    ),
                  ),
                  Text(
                    parts[1],
                    style: GoogleFonts.dmSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : context.colorTextPrimary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SlotGrid extends StatelessWidget {
  final List<TimeSlot> slots;
  final TimeSlot? selected;
  final void Function(TimeSlot) onSelect;

  const _SlotGrid({
    required this.slots,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 3 columns, 2 gaps of 10px
        final cellW = (constraints.maxWidth - 20) / 3;
        final cellH = (cellW * 0.45).clamp(38.0, 50.0);

        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: slots.map((slot) {
            final isSelected = selected?.id == slot.id;
            final isDisabled = !slot.available;

            Color bg, fg, border;
            if (isDisabled) {
              bg = context.isDark
                  ? AppColors.surfaceDark
                  : const Color(0xFFF0EDE8);
              fg = context.colorTextMuted;
              border = context.colorBorder;
            } else if (isSelected) {
              bg = AppColors.primary;
              fg = Colors.white;
              border = AppColors.primary;
            } else {
              bg = context.colorSurface;
              fg = context.colorTextPrimary;
              border = context.colorBorder;
            }

            return GestureDetector(
              onTap: isDisabled ? null : () => onSelect(slot),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: cellW,
                height: cellH,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border),
                ),
                child: Center(
                  child: Text(
                    isDisabled ? '${slot.time}\nFull' : slot.time,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: fg,
                      height: 1.2,
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _BottomBar extends StatelessWidget {
  final bool enabled;
  final VoidCallback onNext;

  const _BottomBar({required this.enabled, required this.onNext});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: context.colorBackground,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: enabled ? onNext : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: enabled ? AppColors.primary : context.colorBorder,
            foregroundColor: enabled ? Colors.white : context.colorTextMuted,
            padding: const EdgeInsets.symmetric(vertical: 15),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Text(
            'Continue',
            style: GoogleFonts.dmSans(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
