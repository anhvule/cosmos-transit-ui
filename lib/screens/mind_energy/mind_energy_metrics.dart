import 'package:flutter/material.dart';

import '../../models/mind_energy.dart';

/// How each Mind & Energy score is named and coloured, on every screen.
class MindEnergyMetric {
  final String key; // matches MindEnergyDriver.metric
  final String label;
  final Color color;
  final double Function(MindEnergyDay) pick;
  const MindEnergyMetric(this.key, this.label, this.color, this.pick);
}

final mindEnergyMetrics = <MindEnergyMetric>[
  MindEnergyMetric(
    'overthinking',
    'Overthinking',
    const Color(0xFFFBBF24),
    (d) => d.overthinking,
  ),
  MindEnergyMetric('vitality', 'Vitality', const Color(0xFF4ADE80), (d) => d.vitality),
  MindEnergyMetric('focus', 'Focus', const Color(0xFF60A5FA), (d) => d.focus),
  MindEnergyMetric(
    'irritability',
    'Irritability',
    const Color(0xFFF87171),
    (d) => d.irritability,
  ),
  MindEnergyMetric(
    'steadiness',
    'Steadiness',
    const Color(0xFFC084FC),
    (d) => d.steadiness,
  ),
];
