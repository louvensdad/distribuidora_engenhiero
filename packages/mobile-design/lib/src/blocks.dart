import 'package:material_ui/material_ui.dart';
import 'eng_icon.dart';
import 'tokens.dart';

/// Cabeçalho das abas (tema escuro): linha pequena em maiúsculas e título grande ("Olá, patrão.").
class EngPageHeader extends StatelessWidget {
  const EngPageHeader({super.key, required this.eyebrow, required this.title, this.subtitle, this.trailing});
  final String eyebrow;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(eyebrow, style: const TextStyle(color: EngColors.muted, fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Semantics(header: true, child: Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600, height: 1.15))),
              if (subtitle != null) ...[
                const SizedBox(height: 6),
                Text(subtitle!, style: const TextStyle(color: EngColors.muted, fontSize: 13)),
              ],
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ]),
      );
}

/// Ícone dentro de um quadrado arredondado com fundo tingido pela cor do setor (verde, ciano, âmbar).
class EngIconBadge extends StatelessWidget {
  const EngIconBadge(this.icon, {super.key, this.color = EngColors.green, this.size = 36});
  final String icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(size * 0.3),
          border: Border.all(color: color.withValues(alpha: 0.22)),
        ),
        child: EngIcon(icon, size: size * 0.5, color: color),
      );
}

/// Título de grupo (ex.: "Operação", "Acesso rápido").
class EngGroupTitle extends StatelessWidget {
  const EngGroupTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 10),
        child: Row(children: [
          Expanded(child: Semantics(header: true,
              child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: EngColors.text)))),
          ?trailing,
        ]),
      );
}

/// Cartão com itens separados por linha (lista agrupada do "Mais").
class EngGroupCard extends StatelessWidget {
  const EngGroupCard({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: EngColors.surface,
          borderRadius: BorderRadius.circular(EngSize.radiusPanel - 4),
          border: Border.all(color: EngColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: Column(children: [
            for (final (i, c) in children.indexed) ...[
              if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
              c,
            ],
          ]),
        ),
      );
}

/// Item de [EngGroupCard]: selo, título, subtítulo e seta.
class EngGroupTile extends StatelessWidget {
  const EngGroupTile({super.key, required this.icon, required this.title, this.subtitle, this.color = EngColors.green, this.onTap});
  final String icon;
  final String title;
  final String? subtitle;
  final Color color;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              EngIconBadge(icon, color: color),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: EngColors.text)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!, style: const TextStyle(color: EngColors.muted, fontSize: 12)),
                  ],
                ]),
              ),
              if (onTap != null) const Icon(Icons.chevron_right, color: EngColors.muted, size: 20),
            ]),
          ),
        ),
      );
}

/// Atalho quadrado do "Acesso rápido": selo e rótulo curto.
class EngQuickAction extends StatelessWidget {
  const EngQuickAction({super.key, required this.icon, required this.label, this.color = EngColors.green, required this.onTap});
  final String icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: EngColors.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(EngSize.radiusControl + 2), side: const BorderSide(color: EngColors.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              EngIconBadge(icon, color: color, size: 32),
              const SizedBox(height: 8),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: EngColors.text)),
            ]),
          ),
        ),
      );
}

/// Linha de movimento recente ("O que aconteceu"): selo, ação, autor e data curta.
class EngActivityRow extends StatelessWidget {
  const EngActivityRow({super.key, required this.icon, required this.title, required this.subtitle, required this.when,
      this.color = EngColors.green, this.onTap, this.divider = true});
  final String icon;
  final String title;
  final String subtitle;
  final String when;
  final Color color;
  final VoidCallback? onTap;
  final bool divider;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: divider ? const BoxDecoration(border: Border(bottom: BorderSide(color: EngColors.border))) : null,
          child: Row(children: [
            EngIconBadge(icon, color: color, size: 34),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 14, color: EngColors.text)),
                const SizedBox(height: 2),
                Text(subtitle, style: const TextStyle(fontSize: 12, color: EngColors.muted)),
              ]),
            ),
            Text(when, style: const TextStyle(fontSize: 12, color: EngColors.muted)),
          ]),
        ),
      );
}

/// Etiqueta pequena (atalhos de setor, filtros).
class EngTag extends StatelessWidget {
  const EngTag(this.text, {super.key, this.onTap});
  final String text;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Material(
        color: EngColors.forest,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: EngColors.border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: Text(text, style: const TextStyle(fontSize: 12, color: EngColors.green, fontWeight: FontWeight.w500)),
            ),
          ),
        ),
      );
}

/// Alternador de duas ou mais opções em faixa (ex.: "Resultado | Categorias").
class EngSegmented extends StatelessWidget {
  const EngSegmented({super.key, required this.options, required this.selected, required this.onChanged});
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: EngColors.surface,
          borderRadius: BorderRadius.circular(EngSize.radiusControl),
          border: Border.all(color: EngColors.border),
        ),
        child: Row(children: [
          for (final (i, o) in options.indexed)
            Expanded(
              child: Semantics(
                selected: i == selected,
                button: true,
                child: Material(
                  color: i == selected ? EngColors.selected : Colors.transparent,
                  borderRadius: BorderRadius.circular(EngSize.radiusControl - 3),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(EngSize.radiusControl - 3),
                    onTap: () => onChanged(i),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: Center(
                        child: Text(o, style: TextStyle(fontSize: 13,
                            color: i == selected ? EngColors.green : EngColors.muted,
                            fontWeight: i == selected ? FontWeight.w600 : FontWeight.w400)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}
