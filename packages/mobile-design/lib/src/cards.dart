import 'package:material_ui/material_ui.dart';
import 'eng_icon.dart';
import 'tokens.dart';

/// Cartão de destaque (verde profundo com borda clara): o número principal da tela.
/// Mostra só valores vindos do servidor; quando o valor é desconhecido, passe `value: null` e ele aparece como
/// "a consultar", nunca como zero (REGRAS_E_VALIDACAO do pacote).
class EngHeroCard extends StatelessWidget {
  const EngHeroCard({super.key, this.eyebrow, required this.label, required this.value, this.footer, this.progress,
      this.wrapValue = false});

  /// Frase em vez de número: quebra em linhas (26 px) em vez de encolher numa linha só.
  final bool wrapValue;

  /// Linha pequena em maiúsculas acima (ex.: "SEU NEGÓCIO • NOVEMBRO 2026").
  final String? eyebrow;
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
          gradient: const LinearGradient(colors: [Color(0xFF1C3A2A), Color(0xFF26503A)], begin: Alignment.topLeft, end: Alignment.bottomRight),
          border: Border.all(color: const Color(0xFF3A6248)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (eyebrow != null) ...[
            Text(eyebrow!, style: const TextStyle(color: soft, fontSize: 11, letterSpacing: 1.1)),
            const SizedBox(height: 10),
          ],
          Text(label, style: const TextStyle(color: soft, fontSize: 13)),
          const SizedBox(height: 4),
          if (wrapValue)
            Text(value ?? 'A consultar',
                style: const TextStyle(color: EngColors.text, fontSize: 26, fontWeight: FontWeight.w700, height: 1.2))
          else
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value ?? 'A consultar',
                  style: const TextStyle(color: EngColors.text, fontSize: 32, fontWeight: FontWeight.w600, letterSpacing: -0.5,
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
  const EngPill(this.text, {super.key, this.color = EngColors.green, this.background = EngColors.selected});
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

/// Número pequeno em cartão (ex.: Despesas, Resultado). `value` nulo = desconhecido: "A consultar", nunca zero.
/// `tint` pinta o fundo com a cor do valor (ex.: resultado negativo); `footer` é a linha pequena de baixo.
class EngStatTile extends StatelessWidget {
  const EngStatTile({super.key, required this.label, required this.value, this.valueColor, this.valueKey, this.icon,
      this.footer, this.tint = false, this.onTap});
  final String label;
  final String? value;
  final Color? valueColor;
  final String? icon;
  final String? footer;
  final bool tint;
  final VoidCallback? onTap;

  /// Chave do texto do valor, para testes.
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    final accent = valueColor ?? EngColors.text;
    final tinted = tint && valueColor != null;
    return Semantics(
      container: true,
      button: onTap != null,
      label: '$label: ${value ?? 'a consultar'}${footer == null ? '' : '. $footer'}',
      excludeSemantics: true,
      child: Material(
        color: tinted ? Color.alphaBlend(accent.withValues(alpha: 0.16), EngColors.surface) : EngColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(EngSize.radiusPanel - 4),
          side: BorderSide(color: tinted ? accent.withValues(alpha: 0.35) : EngColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (icon != null) ...[EngIcon(icon!, size: 16, color: tinted ? accent : EngColors.muted), const SizedBox(width: 6)],
                Expanded(child: Text(label, style: TextStyle(color: tinted ? accent : EngColors.muted, fontSize: 12))),
              ]),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value ?? 'A consultar', key: valueKey,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: value == null ? EngColors.muted : accent,
                        fontStyle: value == null ? FontStyle.italic : null, fontFeatures: const [FontFeature.tabularFigures()])),
              ),
              if (footer != null) ...[
                const SizedBox(height: 6),
                Text(footer!, style: const TextStyle(color: EngColors.muted, fontSize: 11)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// Grade de [EngStatTile] em duas colunas (uma só abaixo de 300 dp de largura).
class EngStatGrid extends StatelessWidget {
  const EngStatGrid({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth < 300 ? 1 : (c.maxWidth >= 720 ? 4 : 2);
        final w = (c.maxWidth - 12 * (cols - 1)) / cols;
        return Wrap(spacing: 12, runSpacing: 12, children: [for (final x in children) SizedBox(width: w, child: x)]);
      });
}

/// Cartão tocável que abre um módulo ou setor: selo opcional, título, subtítulo, linha de detalhe e seta.
class EngNavCard extends StatelessWidget {
  const EngNavCard({super.key, required this.title, this.subtitle, this.detail, this.pill, this.icon, required this.onTap});
  final String title;
  final String? subtitle;
  final String? detail;
  final String? pill;
  final String? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: EngColors.surface,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(EngSize.radiusPanel), side: const BorderSide(color: EngColors.border)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: EngSize.touchTarget),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
                child: Row(children: [
                  if (icon != null) ...[EngIcon(icon!, color: EngColors.green), const SizedBox(width: 14)],
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (pill != null) ...[EngPill(pill!), const SizedBox(height: 10)],
                      Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: EngColors.text)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(subtitle!, style: const TextStyle(color: EngColors.muted, fontSize: 14)),
                      ],
                      if (detail != null) ...[
                        const SizedBox(height: 8),
                        Text(detail!, style: const TextStyle(color: EngColors.text, fontSize: 13)),
                      ],
                    ]),
                  ),
                  if (onTap != null) const EngIcon('arrow', size: 20, color: EngColors.green),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Aviso tocável em faixa clara (atenção quando `attention`, verde quando está tudo em dia). O texto diz o estado.
class EngNoticeCard extends StatelessWidget {
  const EngNoticeCard({super.key, required this.title, this.message, this.attention = false, this.onTap, this.count});
  final String title;

  /// Número em destaque à direita (ex.: 44 decisões); nulo = seta.
  final int? count;
  final String? message;
  final bool attention;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = attention ? EngColors.warning : EngColors.green;
    return Material(
      color: attention ? EngColors.attention : EngColors.selected,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(EngSize.radiusPanel - 4),
        side: BorderSide(color: fg.withValues(alpha: 0.25)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: EngSize.touchTarget),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              EngIcon(attention ? 'approve' : 'check', color: fg, size: 20),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: EngColors.text)),
                  if (message != null) ...[const SizedBox(height: 2), Text(message!, style: TextStyle(color: fg, fontSize: 12))],
                ]),
              ),
              if (count != null)
                Container(
                  constraints: const BoxConstraints(minWidth: 30),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(color: EngColors.background.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(8)),
                  child: Text('$count', textAlign: TextAlign.center,
                      style: TextStyle(color: EngColors.text, fontWeight: FontWeight.w700, fontSize: 13)),
                )
              else if (onTap != null)
                EngIcon('arrow', size: 18, color: fg),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Situação de uma etapa em [EngSteps]. O texto diz a situação; o número e a cor só reforçam.
enum EngStepState { done, current, todo }

/// Etapas numeradas (redesign v2, ex.: "Conferir retirada"): "Sua próxima etapa" em destaque e cada etapa com a
/// situação calculada do estado real do registro (nunca marcada sem o servidor ter confirmado).
class EngSteps extends StatelessWidget {
  const EngSteps({super.key, required this.steps});
  final List<({String title, String detail, EngStepState state})> steps;

  @override
  Widget build(BuildContext context) {
    final next = steps.where((s) => s.state != EngStepState.done).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      EngNoticeCard(
        attention: next != null,
        title: next == null ? 'Todas as etapas concluídas' : 'Sua próxima etapa',
        message: next?.title,
      ),
      const SizedBox(height: 10),
      for (final (i, s) in steps.indexed)
        Semantics(
          container: true,
          label: 'Etapa ${i + 1}: ${s.title}. ${switch (s.state) { EngStepState.done => 'Concluída', EngStepState.current => 'Em andamento', EngStepState.todo => 'Ainda não' }}. ${s.detail}',
          excludeSemantics: true,
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: EngColors.surface,
              borderRadius: BorderRadius.circular(EngSize.radiusPanel),
              border: Border.all(color: s.state == EngStepState.current ? EngColors.green : EngColors.border,
                  width: s.state == EngStepState.current ? 2 : 1),
            ),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle,
                    color: s.state == EngStepState.done ? EngColors.green : EngColors.selected),
                child: s.state == EngStepState.done
                    ? const EngIcon('check', size: 18, color: EngColors.onPrimary)
                    : Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w700, color: EngColors.text)),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text('${switch (s.state) { EngStepState.done => 'Concluída', EngStepState.current => 'Em andamento', EngStepState.todo => 'Ainda não' }} · ${s.detail}',
                    style: const TextStyle(color: EngColors.muted, fontSize: 13)),
              ])),
            ]),
          ),
        ),
    ]);
  }
}
