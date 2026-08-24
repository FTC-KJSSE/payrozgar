/// Renders an hours figure the way a shop owner writes it: `2`, not `2.0`,
/// and `1.5` when there really is a half hour.
///
/// `otHours` is a double all the way from the backend's numeric column, so
/// every zero-OT payslip read "Overtime (0.0 hrs @ ₹80/hr)" before this
/// existed. One formatter, used by every screen that prints hours.
String formatHours(double hours) => hours == hours.roundToDouble()
    ? hours.toInt().toString()
    : hours.toString();
