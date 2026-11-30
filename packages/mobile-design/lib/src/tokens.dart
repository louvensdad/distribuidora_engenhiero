import 'package:flutter/painting.dart';

/// Cores e medidas do pacote de design (tema escuro verde). Não usar valores soltos nas telas.
/// Os textos sobre `surface` e `background` passam de 4,5:1.
abstract final class EngColors {
  static const background = Color(0xFF0D1914);
  static const surface = Color(0xFF192A22);
  static const surfaceRaised = Color(0xFF21372C);
  static const border = Color(0xFF344B3C);
  static const text = Color(0xFFE5ECE5);
  static const muted = Color(0xFFA0B0A4);
  static const green = Color(0xFFA8DF83);
  static const forest = Color(0xFF15271D);
  static const lime = Color(0xFFB8E68E);
  static const cyan = Color(0xFF72C3D0);
  static const violet = Color(0xFFB3A8F0);
  static const warning = Color(0xFFE6BD6C);
  static const error = Color(0xFFFF9292);

  /// Texto e ícones sobre `green`, `forest`, `cyan`, `warning` e `error` (botões cheios, faixas).
  static const onPrimary = Color(0xFF17301F);

  /// Fundo da aba ativa e de seleção.
  static const selected = Color(0xFF2A4432);

  /// Fundo de aviso que pede atenção (aprovações pendentes); texto em `warning` ou `text`.
  static const attention = Color(0xFF3A3323);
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
