import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../models/attendance.dart';
import '../../models/employee.dart';

/// One employee's row: name, a four-way single-letter status control, and —
/// only when relevant — the paid-leave switch and an optional OT field.
/// Single-letter labels are deliberate: twelve rows must fit on a 5-inch
/// screen with no horizontal scroll.
class AttendanceRowTile extends StatefulWidget {
  const AttendanceRowTile({
    super.key,
    required this.employee,
    required this.mark,
    required this.onStatusChanged,
    required this.onLeavePaidChanged,
    required this.onOtHoursChanged,
  });

  final Employee employee;
  final AttendanceMark mark;
  final ValueChanged<String> onStatusChanged;
  final ValueChanged<bool> onLeavePaidChanged;
  final ValueChanged<double> onOtHoursChanged;

  @override
  State<AttendanceRowTile> createState() => _AttendanceRowTileState();
}

class _AttendanceRowTileState extends State<AttendanceRowTile> {
  static const _statuses = [
    ('present', 'P'),
    ('absent', 'A'),
    ('half_day', 'H'),
    ('leave', 'L'),
  ];

  bool _otExpanded = false;
  late final _otController = TextEditingController(
    // Zero shows an empty box, not "0", so the field reads as untouched.
    text: widget.mark.otHours == 0 ? '' : formatHours(widget.mark.otHours),
  );

  @override
  void dispose() {
    _otController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mark = widget.mark;
    _otExpanded = _otExpanded || mark.otHours > 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.employee.name,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              SegmentedButton<String>(
                showSelectedIcon: false,
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                segments: [
                  for (final (value, label) in _statuses)
                    ButtonSegment(value: value, label: Text(label)),
                ],
                selected: {mark.status},
                onSelectionChanged: (selection) =>
                    widget.onStatusChanged(selection.first),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (mark.status == 'leave')
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Paid'),
                      Switch(
                        value: mark.leaveIsPaid,
                        onChanged: widget.onLeavePaidChanged,
                      ),
                    ],
                  ),
                if (_otExpanded)
                  SizedBox(
                    width: 96,
                    child: TextField(
                      controller: _otController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'OT hrs',
                        isDense: true,
                      ),
                      onChanged: (text) {
                        // An emptied box means zero. Treating it as "no
                        // change" left the last typed figure in the draft
                        // while the box read empty, and Save posted it —
                        // the shop paying overtime nobody worked.
                        if (text.trim().isEmpty) {
                          widget.onOtHoursChanged(0);
                          return;
                        }
                        final hours = double.tryParse(text);
                        if (hours != null) widget.onOtHoursChanged(hours);
                      },
                    ),
                  )
                else
                  TextButton(
                    onPressed: () => setState(() => _otExpanded = true),
                    child: const Text('+ OT'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
