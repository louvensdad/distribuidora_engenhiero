import 'package:material_ui/material_ui.dart';
import 'tokens.dart';

/// Cartão de destaque do redesign v2 (verde floresta, texto branco): o número principal da tela.
/// Mostra só valores vindos do servidor; quando o valor é desconhecido, passe `value: null` e ele aparece como
/// "a consultar", nunca como zero (REGRAS_E_VALIDACAO do pacote).
class EngHeroCard extends StatelessWidget {
  const EngHeroCard({super.key, required this.eyebrow, required this.label, required this.value, this.footer, this.progress});

  /// Linha pequena em maiúsculas acima (ex.: "SEU NEGÓCIO • NOVEMBRO 2026").
  final String eyebrow;
  final String label;
  final String? value;
  final String? footer;

  /// 0 a 1; barra lima abaixo do valor (ex.: meta). Nulo = sem barra.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    const soft = Color(0xFFD9E8D5);
    return Semantics(
      container: true,
      label: '$label: ${value ?? 'a consultar'}${footer == null ? '' : '. $footer'}',
      excludeSemantics: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(EngSize.radiusHero),
          gradient: const LinearGradient(colors: [EngColors.forest, Color(0xFF286445)], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(eyebrow, style: const TextStyle(color: soft, fontSize: 12, letterSpacing: 0.4)),
          const SizedBox(height: 10),
          Text(label, style: const TextStyle(color: EngColors.onPrimary, fontSize: 16)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value ?? 'A consultar',
                style: const TextStyle(color: EngColors.onPrimary, fontSize: 32, fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()])),
          ),
          if (progress != null) ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: LinearProgressIndicator(
                value: progress!.clamp(0, 1).toDouble(),
                minHeight: 8,
                color: EngColors.lime,
                backgroundColor: const Color(0x30FFFFFF),
              ),
            ),
          ],
          if (footer != null) ...[
            const SizedBox(height: 8),
            Text(footer!, style: const TextStyle(color: soft, fontSize: 13)),
          ],
        ]),
      ),
    );
  }
}

/// Selo de situação. A cor nunca é a única pista: o texto diz o estado.
class EngPill extends StatelessWidget {
  const EngPill(this.text, {super.key, this.color = EngColors.forest, this.background = EngColors.selected});
  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );
}
