import 'dart:math' as math;

import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

double _lum(Color c) {
  double ch(double v) => v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double contrast(Color a, Color b) {
  final la = _lum(a), lb = _lum(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  // Redesign v2 (ADR-036): todo texto do sistema passa de 4,5:1 (WCAG AA) onde é usado.
  final textos = {
    'text': EngColors.text, 'muted': EngColors.muted, 'green': EngColors.green, 'forest': EngColors.forest,
    'cyan': EngColors.cyan, 'violet': EngColors.violet, 'warning': EngColors.warning, 'error': EngColors.error,
  };
  final fundos = {
    'background': EngColors.background, 'surface': EngColors.surface, 'surfaceRaised': EngColors.surfaceRaised,
    'selected': EngColors.selected, 'attention': EngColors.attention,
  };
  for (final t in textos.entries) {
    for (final f in fundos.entries) {
      test('${t.key} sobre ${f.key} >= 4,5:1', () => expect(contrast(t.value, f.value), greaterThanOrEqualTo(4.5)));
    }
  }
  for (final f in ['green', 'forest', 'cyan', 'warning', 'error', 'violet']) {
    test('onPrimary sobre $f >= 4,5:1', () => expect(contrast(EngColors.onPrimary, textos[f]!), greaterThanOrEqualTo(4.5)));
  }
  test('forest sobre lime >= 4,5:1 (marca e aba ativa)', () => expect(contrast(EngColors.forest, EngColors.lime), greaterThanOrEqualTo(4.5)));
  test('toque mínimo 48 e texto mínimo 12', () {
    expect(EngSize.touchTarget, 48);
    expect(EngSize.caption, greaterThanOrEqualTo(12));
  });
}
