import 'package:flutter/widgets.dart';

/// Design tokens (Stage-2 UX system): one spacing/radius scale for the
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

/// Dialog width cap shared by every sheet (Stage-2: replaces the
/// 452/492/552/592 one-offs scattered across screens).
double dialogWidth(BuildContext context) {
  final w = MediaQuery.sizeOf(context).width;
  return w > 560 ? 520 : w - 48;
}
