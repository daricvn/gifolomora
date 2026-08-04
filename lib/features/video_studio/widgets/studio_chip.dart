import 'package:flutter/material.dart';

/// Small black rounded label used for preview overlay chips (ORIGINAL badge,
/// position readout).
class StudioChip extends StatelessWidget {
  const StudioChip(
    this.text, {
    super.key,
    this.alpha = 0.7,
    this.weight = FontWeight.w700,
  });

  final String text;
  final double alpha;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: alpha),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          text,
          style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: weight),
        ),
      ),
    );
  }
}
