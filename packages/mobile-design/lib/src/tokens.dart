import 'package:flutter/painting.dart';

/// Cores e medidas do pacote de design (redesign v2, ADR-036: tema claro). Não usar valores soltos nas telas.
/// Os nomes continuam semânticos: `green` é o destaque positivo/ação, `error` o negativo, `muted` o texto secundário.
/// Os textos sobre `surface` e `background` passam de 4,5:1 (ver test/tokens_test.dart).
abstract final class EngColors {
  static const background = Color(0xFFF4F6F2);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceRaised = Color(0xFFE8EFE5);
  static const border = Color(0xFFDBE3D8);
  static const text = Color(0xFF19372A);
  static const muted = Color(0xFF5C7065);
  static const green = Color(0xFF256848);
  static const forest = Color(0xFF183E2B);
  static const lime = Color(0xFFC2EF87);
  static const cyan = Color(0xFF1B7186);
  static const violet = Color(0xFF5B4FB3);
  static const warning = Color(0xFF8A5B1A);
  static const error = Color(0xFFB73B45);

  /// Texto e ícones sobre `green`, `forest`, `cyan`, `warning` e `error` (botões cheios, faixas).
  static const onPrimary = Color(0xFFFFFFFF);

  /// Fundo da aba ativa e de seleção.
  static const selected = Color(0xFFE6F0DF);

  /// Fundo de aviso que pede atenção (aprovações pendentes); texto em `warning` ou `text`.
  static const attention = Color(0xFFFDF1DE);
}

abstract final class EngSize {
  static const touchTarget = 48.0;
  static const radiusControl = 12.0;
  static const radiusPanel = 20.0;
  static const radiusHero = 26.0;
  static const space = 8.0;
  static const bodyMobile = 16.0;
  static const caption = 12.0;
  static const headingMobile = 26.0;
}

const engBrandLegalName = 'Distribuidora de Cana Engenheiro Ltda';
const engBrandShortName = 'ENGENHEIRO';
