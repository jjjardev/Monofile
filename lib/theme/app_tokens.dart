import 'package:flutter/widgets.dart';

/// Design tokens: one spacing/radius scale for the
/// whole app instead of per-screen magic numbers.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
}

abstract final class AppRadius {
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 28;
  static BorderRadius get small => BorderRadius.circular(sm);
  static BorderRadius get medium => BorderRadius.circular(md);
  static BorderRadius get large => BorderRadius.circular(lg);
  static BorderRadius get extraLarge => BorderRadius.circular(xl);
}

/// Inset-aware dialog content cap: the usable height above the
/// on-screen keyboard, minus a reserve for the title and action
/// rows, scaled by [fraction].
double dialogMaxHeight(BuildContext context, {double fraction = 0.62}) {
  final mq = MediaQuery.of(context);
  final visible = mq.size.height - mq.viewInsets.bottom - 140;
  final capped = visible * fraction;
  return capped < 160 ? 160 : capped;
}

/// Dialog width cap shared by every sheet.
double dialogWidth(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return w > 560 ? 520 : w - 48;
}
