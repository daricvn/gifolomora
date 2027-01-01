import 'package:flutter/widgets.dart';

class LargeUiTextScaler extends TextScaler {
  const LargeUiTextScaler(this.system);

  final TextScaler system;

  /// Layout breakpoints follow system accessibility settings in both modes.
  static TextScaler layoutOf(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return scaler is LargeUiTextScaler ? scaler.system : scaler;
  }

  @override
  double scale(double fontSize) => system.scale(fontSize) * 1.5;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is LargeUiTextScaler && other.system == system;

  @override
  int get hashCode => system.hashCode;
}
