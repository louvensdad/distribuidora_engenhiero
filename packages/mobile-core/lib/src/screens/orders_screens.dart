import 'dart:async';

import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:engenheiro_design/engenheiro_design.dart';
import 'package:material_ui/material_ui.dart';
import '../labels.dart';
import '../live_changes.dart';
import '../scope.dart';
import '../engenheiro_app.dart' show EngTabs;
import 'owner/kit.dart' show pushScreen;
import 'reports_screens.dart' show isoDate, todaySaoPaulo;

const orderStateLabels = {
  'CONFIRMED': 'Reservado', 'READY': 'Pronto', 'PARTIALLY_FULFILLED': 'Entregue em parte', 'FULFILLED': 'Concluído',
  'CANCELLED': 'Cancelado',
};
const paymentStateLabels = {
  'UNPAID': 'Não pago', 'PARTIALLY_PAID': 'Pago em parte', 'PAID': 'Pago', 'ON_ACCOUNT': 'A prazo autorizado',
  'REFUND_DUE': 'Devolver valor',
};

Widget _row(String label, Widget value) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        SizedBox(width: 120, child: Text(label, style: const TextStyle(color: EngColors.muted, fontSize: 13))),
        const SizedBox(width: 12),
        Expanded(child: value),
      ]),
    );

Future<bool?> _push(BuildContext context, Widget child) {
  final s = EngScope.of(context);
  return Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => EngScope(config: s.config, session: s.session, child: child)));
}

/// R02/R09 — pedidos que a permissão alcança (próprios, para o balcão), com busca por número ou cliente, período
/// (dia civil de São Paulo) e paginação. Situação e pagamento sempre vêm do servidor.
class OrdersScreen extends StatefulWidget {
  /// null = todos os tipos no escopo; 'DELIVERY' no app Entregas.
  const OrdersScreen({super.key, this.type});
  final String? type;
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

const orderPeriods = {'today': 'Hoje', 'week': '7 dias', 'month': '30 dias', 'all': 'Todos'};

class _OrdersScreenState extends State<OrdersScreen> {
  List<OrderInfo>? _items;
  String? _cursor;
  ApiException? _error;
  ApiException? _moreError;
  bool _loadingMore = false;
  String _period = 'today';
  String _query = '';
  final _search = TextEditingController();
  bool _extended = false; // carregou mais páginas: a lista para de se atualizar sozinha (não perde a rolagem)
  VoidCallback? _unsubscribe;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_items == null && _error == null) _load();
    _unsubscribe ??= LiveChanges.of(EngScope.of(context).api).subscribe(_silent);
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    super.dispose();
  }

  Future<void> _silent() async {
    if (_extended || _loadingMore || _items == null) return;
    try {
      final p = await _fetch();
      if (mounted && !_extended) {
        setState(() {
          _items = p.items;
          _cursor = p.nextCursor;
        });
      }
    } on ApiException {
      // mantém a lista que já estava
    }
  }

  ({String? from, String? to}) get _range {
    final today = todaySaoPaulo();
    final to = isoDate(today.add(const Duration(days: 1)));
    return switch (_period) {
      'today' => (from: isoDate(today), to: to),
      'week' => (from: isoDate(today.subtract(const Duration(days: 6))), to: to),
      'month' => (from: isoDate(today.subtract(const Duration(days: 29))), to: to),
      _ => (from: null, to: null),
    };
  }

  Future<ApiPage<OrderInfo>> _fetch({String? cursor}) {
    final r = _range;
    return EngScope.of(context).api.orders(limit: 25, query: _query.isEmpty ? null : _query, from: r.from, to: r.to, cursor: cursor,
        type: widget.type);
  }

  Future<void> _load() async {
    setState(() {
      _extended = false;
      _items = null;
      _error = null;
      _moreError = null;
    });
    try {
      final p = await _fetch();
      if (mounted) {
        setState(() {
          _items = p.items;
          _cursor = p.nextCursor;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _more() async {
    setState(() {
      _loadingMore = true;
      _extended = true;
      _moreError = null;
    });
    try {
      final p = await _fetch(cursor: _cursor);
      if (mounted) {
        setState(() {
          _items = [...?_items, ...p.items];
          _cursor = p.nextCursor;
        });
      }
    } on ApiException catch (e) {
      // O que já foi carregado continua na tela.
      if (mounted) setState(() => _moreError = e);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Widget _filters() => Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: EngColors.selected, borderRadius: BorderRadius.circular(EngSize.radiusPanel)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Buscar, filtrar e conferir', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: EngColors.text)),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              labelText: 'Buscar pelo número ou cliente',
              prefixIcon: const Padding(padding: EdgeInsets.all(12), child: EngIcon('search', size: 18)),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Limpar busca',
                      icon: const EngIcon('close', size: 18, semanticLabel: 'Limpar busca'),
                      onPressed: () {
                        _search.clear();
                        _query = '';
                        _load();
                      },
                    ),
            ),
            onSubmitted: (v) {
              _query = v.trim();
              _load();
            },
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final e in orderPeriods.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: _period == e.key,
                onSelected: (_) {
                  _period = e.key;
                  _load();
                },
              ),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    Widget list;
    if (_error != null) {
      list = _error!.isForbidden
          ? const ForbiddenStateView()
          : ErrorStateView(message: _error!.message, requestId: _error!.requestId, offline: _error!.isNetwork, onRetry: _load);
    } else if (_items == null) {
      list = const LoadingState();
    } else if (_items!.isEmpty) {
      list = EmptyState(
          title: _query.isNotEmpty ? 'Nada encontrado para “$_query”' : (_period == 'all' ? 'Nenhum pedido' : 'Nenhum pedido neste período'));
    } else {
      final n = _items!.length;
      list = RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          itemCount: n + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            if (i == n) {
              if (_moreError != null) {
                return Column(children: [
                  Text(_moreError!.isNetwork ? 'Sem conexão. Os pedidos acima continuam valendo.' : _moreError!.message,
                      style: const TextStyle(color: EngColors.error)),
                  TextButton(onPressed: _more, child: const Text('Tentar novamente')),
                ]);
              }
              if (_cursor != null) {
                return OutlinedButton(onPressed: _loadingMore ? null : _more, child: Text(_loadingMore ? 'Carregando…' : 'Carregar mais'));
              }
              return Text('$n pedido(s) — fim da lista', textAlign: TextAlign.center, style: const TextStyle(color: EngColors.muted, fontSize: 12));
            }
            final o = _items![i];
            return Card(
              child: InkWell(
                onTap: () async {
                  await _push(context, OrderDetailScreen(id: o.id));
                  _load();
                },
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('#${o.number} ${o.customerName}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                    Text('${o.lines.isEmpty ? '' : formatQty(o.lines.first.quantity, o.lines.first.unit)} · ${formatMoney(o.total)}'
                        '${o.createdAt == null ? '' : ' · ${formatDateTime(DateTime.parse(o.createdAt!))}'}'),
                    _row('Situação', Text(orderStateLabels[o.state] ?? o.state)),
                    _row('Pagamento', Text(paymentStateLabels[o.paymentState] ?? o.paymentState,
                        style: TextStyle(color: o.paymentState == 'PAID' ? EngColors.green : EngColors.violet))),
                  ]),
                ),
              ),
            );
          },
        ),
      );
    }
    return Scaffold(
      floatingActionButton: me.can(widget.type == 'DELIVERY' ? 'orders.delivery.create' : 'orders.pickup.create')
          ? FloatingActionButton.extended(
              onPressed: () async {
                final created = await _push(context, NewOrderScreen(type: widget.type == 'DELIVERY' ? 'DELIVERY' : 'PICKUP'));
                if (created == true) _load();
              },
              icon: const EngIcon('plus', color: EngColors.onPrimary),
              label: const Text('Novo pedido'),
            )
          : null,
      body: EngReadableWidth(child: Column(children: [_filters(), Expanded(child: list)])),
    );
  }
}

/// Novo pedido (retirada ou entrega): preço e total calculados pelo servidor; reserva o estoque ao salvar.
/// Cliente e produto por busca no servidor (a lista não fica presa aos primeiros cadastros).
class NewOrderScreen extends StatefulWidget {
  const NewOrderScreen({super.key, this.type = 'PICKUP'});
  final String type;
  @override
  State<NewOrderScreen> createState() => _NewOrderScreenState();
}

class _NewOrderScreenState extends State<NewOrderScreen> {
  List<Customer>? _customers;
  List<Product>? _products;
  ApiException? _loadError;
  String? _customer;
  String? _product;
  bool _single = false; // um produto só (a cana, ADR-045): já escolhido, sem busca nem campo Produto
  String _unit = '';
  /// Medida ainda não escolhida (produto com pilhas: o vendedor diz qual cana, nada vem marcado sem querer).
  static const _unchosen = '?';
  String? _unitError;
  String? _payError;

  /// Medida inicial: com pilhas (cana de 2/3/4), obriga escolher; sem pilhas, a unidade-base.
  static String _initialUnit(Product? p) =>
      p != null && p.conversions.any((c) => saleOnlyUnits.contains(c.unit)) ? _unchosen : '';
  final _qty = TextEditingController();
  final _key = ApiClient.newIdempotencyKey();
  bool _busy = false;
  ApiException? _error;
  final _customerSearch = TextEditingController();
  final _productSearch = TextEditingController();
  final _address = TextEditingController();
  final _reference = TextEditingController();
  final _contact = TextEditingController();
  String? _agreed;
  final Map<String, Customer> _seenCustomers = {};
  final Map<String, Product> _seenProducts = {};
  bool get _delivery => widget.type == 'DELIVERY';
  // Cliente rápido (ADR-046): a lista aparece enquanto digita ("P" → Paulo, Pedro); um toque escolhe.
  Timer? _typing;
  List<Customer> _suggestions = const [];
  bool _creatingCustomer = false;

  @override
  void dispose() {
    _typing?.cancel();
    super.dispose();
  }

  void _onCustomerTyped(String v) {
    final c = _customer == null ? null : _seenCustomers[_customer];
    if (c != null && v != c.name) setState(() => _customer = null);
    _typing?.cancel();
    if (v.trim().isEmpty) {
      setState(() => _suggestions = const []);
      return;
    }
    _typing = Timer(const Duration(milliseconds: 300), _suggest);
  }

  Future<void> _suggest() async {
    final q = _customerSearch.text.trim();
    try {
      final page = await EngScope.of(context).api.customers(query: q, limit: 6);
      if (!mounted || _customerSearch.text.trim() != q) return;
      setState(() {
        for (final x in page.items) {
          _seenCustomers[x.id] = x;
        }
        _suggestions = page.items;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _pickCustomer(Customer c) {
    FocusScope.of(context).unfocus();
    setState(() {
      _seenCustomers[c.id] = c;
      _customer = c.id;
      _customerSearch.text = c.name;
      _suggestions = const [];
      if (_delivery) {
        if (_address.text.isEmpty && c.address != null) _address.text = c.address!;
        if (_contact.text.isEmpty && c.contact != null) _contact.text = c.contact!;
      }
    });
  }

  Future<void> _newCustomer() async {
    final name = _customerSearch.text.trim();
    setState(() => _creatingCustomer = true);
    try {
      final c = await EngScope.of(context).api.createCustomer(name: name);
      if (mounted) _pickCustomer(c);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _creatingCustomer = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_customers == null && _loadError == null) _load();
  }

  Future<void> _searchProducts() async {
    try {
      final p = await EngScope.of(context).api.products(limit: 25, query: _productSearch.text.trim().isEmpty ? null : _productSearch.text.trim());
      final ok = p.items.where((x) => x.baseUnitConfirmed).toList();
      if (mounted) {
        setState(() {
          for (final x in ok) {
            _seenProducts[x.id] = x;
          }
          _products = [if (_product != null && !ok.any((x) => x.id == _product)) _seenProducts[_product]!, ...ok];
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  Future<void> _load() async {
    final api = EngScope.of(context).api;
    try {
      final c = await api.customers();
      final p = await api.products(limit: 25);
      for (final x in c.items) {
        _seenCustomers[x.id] = x;
      }
      for (final x in p.items) {
        _seenProducts[x.id] = x;
      }
      if (mounted) {
        setState(() {
          _customers = c.items;
          _products = p.items.where((x) => x.baseUnitConfirmed).toList();
          _single = p.items.length == 1 && _products!.length == 1;
          if (_single) {
            _product = _products!.first.id;
            _unit = _initialUnit(_products!.first);
          }
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e);
    }
  }

  /// Taxa de entrega (ADR-047) que este pedido paga por unidade; null se não houver (ou se for retirada).
  String? _fee(Product? p) {
    final f = p?.deliveryFee;
    if (!_delivery || f == null || (double.tryParse(f) ?? 0) <= 0) return null;
    return f;
  }

  /// Preço da unidade com a taxa, em centavos exatos (sem ponto flutuante): só para mostrar; o servidor calcula o total.
  String _withFee(String price, Product? p) {
    int cents(String v) {
      final parts = v.split('.');
      final frac = (parts.length > 1 ? parts[1] : '').padRight(2, '0').substring(0, 2);
      return int.parse(parts[0]) * 100 + int.parse(frac);
    }
    final t = cents(price) + cents(_fee(p) ?? '0');
    return '${t ~/ 100}.${(t % 100).toString().padLeft(2, '0')}';
  }

  /// Total só para mostrar (quantidade × preço da unidade, com a taxa na entrega); o servidor calcula o de verdade.
  String? _estimate(Product? p, String? unit, String? price) {
    final m = RegExp(r'^(\d{1,9})(?:[.,](\d{1,3}))?$').firstMatch(_qty.text.trim());
    if (price == null || m == null || _unit == _unchosen) return null;
    final qMilli = int.parse(m[1]!) * 1000 + int.parse((m[2] ?? '').padRight(3, '0'));
    if (qMilli <= 0) return null;
    final unitPrice = _fee(p) == null ? price : _withFee(price, p);
    final parts = unitPrice.split('.');
    final cents = int.parse(parts[0]) * 100 + int.parse((parts.length > 1 ? parts[1] : '').padRight(2, '0').substring(0, 2));
    final t = (cents * qMilli + 500) ~/ 1000; // centavos, meia unidade para cima (como o servidor)
    return '${t ~/ 100}.${(t % 100).toString().padLeft(2, '0')}';
  }

  String? _fe(String f) => _error?.fieldErrors.where((e) => e.field == f).map((e) => e.message).firstOrNull;

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final o = await EngScope.of(context).api.createOrder(
          idempotencyKey: _key, customerId: _customer ?? '', items: [(productId: _product ?? '', unit: _unit, quantity: _qty.text)],
          type: widget.type,
          delivery: _delivery
              ? (address: _address.text, reference: _reference.text, contact: _contact.text, agreedPayment: _agreed)
              : null,
          pickupPayment: _delivery ? null : _agreed);
      if (!mounted) return;
      final s = EngScope.of(context);
      await Navigator.of(context).pushReplacement(MaterialPageRoute<bool>(
          builder: (_) => EngScope(config: s.config, session: s.session, child: OrderDetailScreen(id: o.id))), result: true);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _busy = false;
        });
      }
    }
  }

  /// Redesign v2 (desenho novo-pedido): uma etapa para conferir antes de reservar. O total sai do servidor ao salvar.
  Future<void> _review(Product? p, String? unit, String? price) async {
    final c = _customers?.where((x) => x.id == _customer).firstOrNull ?? _seenCustomers[_customer];
    const agreed = {'CASH': 'Dinheiro na entrega', 'PIX': 'Pix', 'DEBIT': 'Débito na entrega', 'CREDIT': 'Crédito na entrega'};
    Widget kv(String k, String v) => Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 120, child: Text(k, style: const TextStyle(color: EngColors.muted))),
          Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]));
    final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true, builder: (d) => SafeArea(
        child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Confira o pedido', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
          const Text('Nada foi reservado ainda.', style: TextStyle(color: EngColors.muted)),
          const SizedBox(height: 12),
          kv('Tipo', _delivery ? 'Entrega' : 'Retirada no balcão'),
          kv('Cliente', c?.name ?? '—'),
          kv('Produto', p?.name ?? '—'),
          kv('Quantidade', _qty.text.trim().isEmpty ? '—' : '${_qty.text.trim()} ${unit == null ? '' : unitLabel(unit, _qty.text.trim())}'),
          kv('Preço vigente', price == null ? 'sem preço nesta medida' : formatMoney(price)),
          if (price != null && _fee(p) != null) ...[
            kv('Taxa de entrega', '${formatMoney(_fee(p))} por unidade'),
            kv('Preço na entrega', formatMoney(_withFee(price, p))),
          ],
          if (_estimate(p, unit, price) != null) kv('Total estimado', formatMoney(_estimate(p, unit, price))),
          if (_delivery) ...[
            if (_address.text.trim().isNotEmpty) kv('Endereço', _address.text.trim()),
            kv('Pagamento', agreed[_agreed] ?? '—'),
          ] else
            kv('Pagamento', pickupPaymentLabels[_agreed] ?? '—'),
          const SizedBox(height: 4),
          const Text('O total é calculado pelo servidor com a tabela vigente e o estoque fica reservado ao salvar.',
              style: TextStyle(color: EngColors.muted, fontSize: 12)),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Salvar e reservar')),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: () => Navigator.pop(d, false), child: const Text('Corrigir')),
        ]))));
    if (ok == true) await _save();
  }

  @override
  Widget build(BuildContext context) {
    final p = _products?.where((x) => x.id == _product).firstOrNull;
    final unit = _unit.isEmpty ? p?.baseUnit : _unit;
    final price = p?.prices[unit];
    Widget body;
    if (_loadError != null) {
      body = ErrorStateView(message: _loadError!.message, requestId: _loadError!.requestId, offline: _loadError!.isNetwork, onRetry: _load);
    } else if (_customers == null) {
      body = const LoadingState();
    } else {
      body = ListView(padding: const EdgeInsets.all(16), children: [
        TextField(
          controller: _customerSearch,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: 'Cliente *',
            hintText: 'Digite o começo do nome',
            errorText: _fe('customer_id'),
            prefixIcon: const Padding(padding: EdgeInsets.all(12), child: EngIcon('search', size: 18)),
            suffixIcon: _customer != null ? const Padding(padding: EdgeInsets.all(12), child: EngIcon('check', size: 18, color: EngColors.green)) : null,
          ),
          onChanged: _onCustomerTyped,
        ),
        if (_customer == null && _customerSearch.text.trim().isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 4, bottom: 8),
            child: Column(children: [
              for (final c in _suggestions)
                ListTile(
                  dense: true,
                  title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: c.address == null ? null : Text(c.address!, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => _pickCustomer(c),
                ),
              if (EngScope.of(context).me.can('customers.create'))
                ListTile(
                  dense: true,
                  leading: const EngIcon('plus', size: 18),
                  title: Text('Cadastrar “${_customerSearch.text.trim()}” como cliente novo'),
                  enabled: !_creatingCustomer,
                  onTap: _newCustomer,
                ),
            ]),
          ),
        if (_delivery) ...[
          const SizedBox(height: 12),
          if (EngScope.of(context).me.canSeeField('delivery_address')) ...[
            TextField(controller: _address, decoration: InputDecoration(labelText: 'Endereço de entrega *', errorText: _fe('delivery.address'))),
            TextField(controller: _reference, decoration: const InputDecoration(labelText: 'Referência')),
          ] else
            const Text('Endereço: sua permissão não inclui endereço de entrega.', style: TextStyle(color: EngColors.warning)),
          if (EngScope.of(context).me.canSeeField('operational_contact'))
            TextField(controller: _contact, decoration: const InputDecoration(labelText: 'Contato no local')),
          DropdownButtonFormField<String>(
            initialValue: _agreed,
            isExpanded: true,
            decoration: InputDecoration(labelText: 'Pagamento combinado *', errorText: _fe('delivery.agreed_payment')),
            items: const [
              DropdownMenuItem(value: 'CASH', child: Text('Dinheiro na entrega')),
              DropdownMenuItem(value: 'PIX', child: Text('Pix')),
              DropdownMenuItem(value: 'DEBIT', child: Text('Débito na entrega')),
              DropdownMenuItem(value: 'CREDIT', child: Text('Crédito na entrega')),
            ],
            onChanged: (v) => setState(() => _agreed = v),
          ),
        ],
        const SizedBox(height: 12),
        if (_single && _fe('items[0].product_id') != null)
          Text(_fe('items[0].product_id')!, style: const TextStyle(color: EngColors.error)),
        if (!_single) ...[
        TextField(
          controller: _productSearch,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(labelText: 'Buscar produto', prefixIcon: Padding(padding: EdgeInsets.all(12), child: EngIcon('search', size: 18))),
          onSubmitted: (_) => _searchProducts(),
        ),
        DropdownButtonFormField<String>(
          key: ValueKey('p${_products!.length}${_products!.firstOrNull?.id}'),
          initialValue: _product,
          isExpanded: true,
          decoration: InputDecoration(labelText: 'Produto *', errorText: _fe('items[0].product_id')),
          items: [for (final x in _products!) DropdownMenuItem(value: x.id, child: Text(x.name, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() {
            _product = v;
            _unit = _initialUnit(_products!.where((x) => x.id == v).firstOrNull);
          }),
        ),
        ],
        if (p != null)
          DropdownButtonFormField<String>(
            key: ValueKey('u$_product'),
            initialValue: _unit == _unchosen ? null : _unit,
            isExpanded: true,
            decoration: InputDecoration(
                labelText: _unit == _unchosen || saleOnlyUnits.contains(_unit) ? 'Qual cana? *' : 'Medida',
                hintText: 'Cana de 2, de 3 ou de 4',
                errorText: _fe('items[0].unit') ?? _unitError),
            items: [
              // Pilhas primeiro, na ordem 2, 3, 4 (ADR-045); a dúzia inteira por último.
              for (final u in saleOnlyUnits)
                if (p.conversions.any((c) => c.unit == u)) DropdownMenuItem(value: u, child: Text(unitLabel(u, '1'))),
              for (final c in p.conversions.where((c) => !saleOnlyUnits.contains(c.unit)))
                DropdownMenuItem(value: c.unit, child: Text(unitLabel(c.unit))),
              DropdownMenuItem(value: '', child: Text(unitLabel(p.baseUnit))),
            ],
            onChanged: (v) => setState(() {
              _unit = v ?? '';
              _unitError = null;
            }),
          ),
        if (p != null)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 12), // folga para o rótulo flutuante de Quantidade
            child: Text(_unit == _unchosen
                    ? 'Escolha a cana para ver o preço'
                    : price == null
                        ? 'Sem preço nesta medida'
                        : 'Preço vigente: ${formatMoney(price)} por ${unitLabel(unit!, '1')}'
                            '${_fee(p) == null ? '' : ' + ${formatMoney(_fee(p))} de entrega = ${formatMoney(_withFee(price, p))}'}',
                style: const TextStyle(color: EngColors.muted)),
          ),
        TextField(controller: _qty, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: 'Quantidade *', errorText: _fe('items[0].quantity'))),
        if (_estimate(p, unit, price) != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Total: ${formatMoney(_estimate(p, unit, price))}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
        if (!_delivery) ...[
          const SizedBox(height: 12),
          // ADR-048: o balconista diz como o cliente pagou; o patrão vê. Não confirma dinheiro no caixa.
          DropdownButtonFormField<String>(
            initialValue: _agreed,
            isExpanded: true,
            decoration: InputDecoration(labelText: 'Como o cliente pagou? *', errorText: _fe('agreed_payment') ?? _payError),
            items: [
              for (final e in pickupPaymentLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() {
              _agreed = v;
              _payError = null;
            }),
          ),
        ],
        if (_error != null && _error!.fieldErrors.isEmpty)
          Padding(padding: const EdgeInsets.only(top: 8),
              child: Semantics(liveRegion: true, child: Text(
                  _error!.isNetwork
                      ? 'Sem resposta do servidor: o pedido pode ou não ter sido salvo. Toque em salvar de novo — '
                          'o mesmo pedido não é criado duas vezes.'
                      : _error!.message,
                  style: const TextStyle(color: EngColors.error)))),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : () {
          if (_unit == _unchosen) {
            setState(() => _unitError = 'Escolha a cana de 2, de 3 ou de 4');
            return;
          }
          if (!_delivery && _agreed == null) {
            setState(() => _payError = 'Diga como o cliente pagou (ou Pendente)');
            return;
          }
          _review(p, unit, price);
        }, child: Text(_busy ? 'Salvando…' : 'Revisar pedido')),
        const SizedBox(height: 8),
        const Text('O total é calculado pelo servidor com a tabela vigente.', style: TextStyle(color: EngColors.muted, fontSize: 12)),
      ]);
    }
    return Scaffold(appBar: AppBar(title: Text(_delivery ? 'Novo pedido de entrega' : 'Novo pedido')), body: EngReadableWidth(child: body));
  }
}

/// Pedido: R04 — receber em dinheiro (troco calculado pelo servidor) ou Pix (aguarda conferência) e registrar a retirada.
class OrderDetailScreen extends StatefulWidget {
  const OrderDetailScreen({super.key, required this.id});
  final String id;
  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  OrderInfo? _o;
  ApiException? _error;
  String _method = 'CASH';
  final _presented = TextEditingController();
  String _payKey = ApiClient.newIdempotencyKey();
  String _fulfillKey = ApiClient.newIdempotencyKey();
  bool _busy = false;
  String? _change;
  String? _payMessage;
  String? _uncertainMsg;
  VoidCallback? _unsubscribe;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_o == null && _error == null) _load();
    _unsubscribe ??= LiveChanges.of(EngScope.of(context).api).subscribe(() {
      if (!_busy) _silent(); // nunca no meio de um envio: o resultado do envio é que manda
    });
  }

  @override
  void dispose() {
    _unsubscribe?.call();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final o = await EngScope.of(context).api.order(widget.id);
      if (mounted) setState(() => _o = o);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _silent() async {
    try {
      final o = await EngScope.of(context).api.order(widget.id);
      if (mounted && !_busy) setState(() => _o = o);
    } on ApiException catch (e) {
      if (mounted && (e.isForbidden || e.status == 404)) setState(() => _error = e); // falha de rede: mantém a tela
    }
  }

  Future<void> _pay() async {
    final api = EngScope.of(context).api;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final r = await api.payOrder(orderId: widget.id, idempotencyKey: _payKey, method: _method, amount: _o!.balanceDue,
          presentedCash: _method == 'CASH' ? _presented.text : null);
      setState(() {
        _uncertainMsg = null;
        _o = r.order;
        _change = r.payments.first.changeGiven;
        _payMessage = r.payments.first.state == 'PENDING' ? 'Pix registrado: aguardando conferência. Ainda não está pago.' : null;
        _payKey = ApiClient.newIdempotencyKey();
      });
    } on ApiException catch (e) {
      if (e.isNetwork) {
        await _uncertain('recebimento');
      } else {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Sem resposta do servidor depois de enviar: NÃO sabemos se foi registrado. Nada é dado como pago/retirado no
  /// aparelho; tentamos ler a situação real e mantemos a mesma chave — repetir nunca duplica.
  Future<void> _uncertain(String what) async {
    setState(() => _uncertainMsg = 'Sem resposta do servidor: não dá para saber se o $what foi registrado. '
        'Conferindo a situação real do pedido…');
    try {
      final o = await EngScope.of(context).api.order(widget.id);
      if (mounted) {
        setState(() {
          _o = o;
          _uncertainMsg = 'A conexão caiu durante o envio. A situação abaixo é a do servidor agora. '
              'Se ainda faltar, toque de novo: o mesmo envio não é registrado duas vezes.';
        });
      }
    } on ApiException {
      if (mounted) {
        setState(() => _uncertainMsg = 'Sem conexão. Não sabemos se o $what foi registrado — não entregue a mercadoria '
            'nem devolva troco ainda. Quando a conexão voltar, toque de novo: o mesmo envio não é duplicado.');
      }
    }
  }

  /// Etapas do desenho "Conferir retirada", só a partir do estado do servidor. Pagamento e retirada são etapas
  /// separadas: retirar não significa que foi pago, nem o contrário.
  List<({String title, String detail, EngStepState state})> _steps(OrderInfo o) {
    const separado = {'READY', 'PARTIALLY_FULFILLED', 'FULFILLED'};
    final pago = o.paymentState == 'PAID' || o.paymentState == 'ON_ACCOUNT';
    final retirado = o.state == 'FULFILLED';
    final entrega = o.type == 'DELIVERY';
    EngStepState st(bool done, bool started) => done ? EngStepState.done : (started ? EngStepState.current : EngStepState.todo);
    return [
      (title: 'Pedido confirmado', detail: 'Estoque reservado ao salvar', state: EngStepState.done),
      (title: 'Pagamento identificado', detail: pago
          ? (paymentStateLabels[o.paymentState] ?? o.paymentState)
          : o.pending != '0.00' ? 'Aguardando conferência de ${formatMoney(o.pending)}' : 'Falta ${formatMoney(o.balanceDue)}',
        state: st(pago, o.pending != '0.00' || o.paid != '0.00')),
      (title: 'Separação', detail: separado.contains(o.state)
          ? (entrega ? 'Pronto para sair na entrega' : 'Pronto para retirada') : 'Separar a mercadoria do pedido',
        state: st(separado.contains(o.state), false)),
      (title: entrega ? 'Entrega concluída' : 'Retirada concluída', detail: retirado ? 'Mercadoria entregue ao cliente'
          : o.state == 'PARTIALLY_FULFILLED' ? 'Entregue em parte'
          : entrega ? 'Confirmar quando entregar no endereço' : 'Confirmar quando o cliente levar',
        state: st(retirado, o.state == 'PARTIALLY_FULFILLED')),
    ];
  }

  Future<void> _fulfill() async {
    final api = EngScope.of(context).api;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final o = await api.fulfillOrder(orderId: widget.id, idempotencyKey: _fulfillKey);
      setState(() {
        _uncertainMsg = null;
        _o = o;
        _fulfillKey = ApiClient.newIdempotencyKey();
      });
      messenger.showSnackBar(const SnackBar(content: Text('Retirada registrada.')));
    } on ApiException catch (e) {
      if (e.isNetwork) {
        await _uncertain('registro da retirada');
      } else {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final o = _o;
    Widget body;
    if (_error != null) {
      body = _error!.isForbidden || _error!.status == 404
          ? const ForbiddenStateView()
          : ErrorStateView(message: _error!.message, requestId: _error!.requestId, onRetry: _load);
    } else if (o == null) {
      body = const LoadingState();
    } else {
      body = ListView(padding: const EdgeInsets.all(16), children: [
        Text(o.customerName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        _row('Situação', Text(orderStateLabels[o.state] ?? o.state)),
        _row('Pagamento', Text(
            // Informado pelo balconista e ainda não conferido no caixa: não é "não pago", é "aguardando conferência".
            o.paymentState == 'UNPAID' && o.type == 'PICKUP' && o.agreedPayment != null && o.agreedPayment != 'PENDING'
                ? 'Aguardando conferência'
                : paymentStateLabels[o.paymentState] ?? o.paymentState,
            style: TextStyle(color: o.paymentState == 'PAID' ? EngColors.green : EngColors.violet))),
        if (o.type == 'PICKUP' && o.agreedPayment != null)
          _row('Cliente pagou', Text(pickupPaymentLabels[o.agreedPayment] ?? o.agreedPayment!,
              style: TextStyle(color: o.agreedPayment == 'PENDING' ? EngColors.warning : null))),
        _row('Cadastrado por', Text(o.createdByName)),
        const SizedBox(height: 12),
        if (o.state == 'CANCELLED')
          const EngNoticeCard(attention: true, title: 'Pedido cancelado', message: 'O motivo e o autor estão no histórico do pedido.')
        else
          EngSteps(steps: _steps(o)),
        if (_uncertainMsg != null)
          Semantics(
            liveRegion: true,
            child: Card(
              color: EngColors.surfaceRaised,
              child: Padding(padding: const EdgeInsets.all(12), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const EngIcon('offline', size: 20, color: EngColors.warning),
                const SizedBox(width: 8),
                Expanded(child: Text(_uncertainMsg!, style: const TextStyle(color: EngColors.warning))),
              ])),
            ),
          ),
        const SizedBox(height: 8),
        for (final l in o.lines)
          Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.productName, style: const TextStyle(fontWeight: FontWeight.w600)),
            _row('Quantidade', Text('${formatQty(l.quantity, l.unit)} × ${formatMoney(l.unitPrice)}')),
            _row('Valor', Text(formatMoney(l.net))),
            _row('Pendente', Text(formatQty(l.remaining, l.unit))),
          ]))),
        _row('Total', Text(formatMoney(o.total), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18))),
        DiscountBox(order: o, onChanged: _load),
        _row('Pago', Text(formatMoney(o.paid))),
        if (o.pending != '0.00') _row('Aguardando', Text(formatMoney(o.pending))),
        if (_change != null && _change != '0.00')
          Semantics(
            liveRegion: true,
            child: Card(
              color: EngColors.surfaceRaised,
              child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
                const Text('Troco a entregar', style: TextStyle(color: EngColors.muted)),
                Text(formatMoney(_change), style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: EngColors.green)),
              ])),
            ),
          ),
        if (_payMessage != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_payMessage!, style: const TextStyle(color: EngColors.warning))),
        if (o.open && o.owes && (me.can('payments.confirm') || me.can('payments.create'))) ...[
          const SizedBox(height: 16),
          Text('Receber ${formatMoney(o.balanceDue)}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'CASH', label: Text('Dinheiro')), ButtonSegment(value: 'PIX', label: Text('Pix'))],
            selected: {_method},
            onSelectionChanged: (v) => setState(() => _method = v.first),
          ),
          if (_method == 'CASH')
            TextField(controller: _presented, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Dinheiro apresentado (R\$) *', helperText: 'O troco é calculado pelo servidor')),
          const SizedBox(height: 8),
          FilledButton(onPressed: _busy ? null : _pay, child: Text(_busy ? 'Registrando…' : 'Registrar recebimento')),
        ],
        if (o.open && me.can('orders.pickup.confirm')) ...[
          const SizedBox(height: 16),
          OutlinedButton(onPressed: _busy ? null : _fulfill, child: const Text('Registrar retirada')),
          const Text('Só é entregue o que está pago (Pix aguardando não conta).', style: TextStyle(color: EngColors.muted, fontSize: 12)),
        ],
        if (o.paid != '0.00' || o.state == 'FULFILLED') ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () => _push(context, OrderReceiptScreen(id: o.id)),
            icon: const EngIcon('document', size: 18),
            label: const Text('Comprovante para o cliente'),
          ),
        ],
      ]);
    }
    return Scaffold(appBar: AppBar(title: Text(o == null ? 'Pedido' : 'Pedido #${o.number}')), body: EngReadableWidth(child: body));
  }
}

/// R08 — meu caixa do turno: fundo, recebimentos próprios em dinheiro, esperado e contagem. Sem saldo da empresa.
class CashScreen extends StatefulWidget {
  const CashScreen({super.key});
  @override
  State<CashScreen> createState() => _CashScreenState();
}

class _CashScreenState extends State<CashScreen> {
  CashSessionInfo? _s;
  bool _loaded = false;
  ApiException? _error;
  final _fund = TextEditingController();
  final _counted = TextEditingController();
  final _just = TextEditingController();
  String _key = ApiClient.newIdempotencyKey();
  bool _busy = false;
  String? _closedMessage;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded && _error == null) _load();
  }

  Future<void> _load() async {
    try {
      final s = await EngScope.of(context).api.currentCash();
      if (mounted) {
        setState(() {
          _s = s;
          _loaded = true;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await f();
      _key = ApiClient.newIdempotencyKey();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = EngScope.of(context).api;
    if (_error != null) {
      return _error!.isForbidden ? const ForbiddenStateView() : ErrorStateView(message: _error!.message, requestId: _error!.requestId, onRetry: _load);
    }
    if (!_loaded) return const LoadingState();
    final s = _s;
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (_closedMessage != null) Card(child: Padding(padding: const EdgeInsets.all(12), child: Text(_closedMessage!))),
      if (s == null) ...[
        const Text('Nenhum caixa aberto.', style: TextStyle(fontSize: 16)),
        TextField(controller: _fund, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Fundo de troco (R\$) *')),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : () => _run(() async {
            final n = await api.openCash(idempotencyKey: _key, openingFloat: _fund.text);
            setState(() {
              _s = n;
              _closedMessage = null;
            });
          }),
          child: const Text('Abrir caixa'),
        ),
      ] else ...[
        // Redesign v2 (desenho retirada-caixa): blocos do turno, só com valores do servidor. "Outros meios" não entram
        // na gaveta e não há registro próprio de sangria: as retiradas de dinheiro são as saídas da gaveta.
        const Align(alignment: Alignment.centerLeft, child: EngPill('CAIXA ABERTO')),
        const SizedBox(height: 8),
        _row('Fundo de abertura', Text(formatMoney(s.openingFloat))),
        _row('Entradas em dinheiro', Text(formatMoney(s.cashIn))),
        _row('Saídas da gaveta', Text(formatMoney(s.cashOut))),
        const Padding(padding: EdgeInsets.only(left: 132), child: Text('Sangrias, devoluções e gastos',
            style: TextStyle(color: EngColors.muted, fontSize: 12))),
        const SizedBox(height: 4),
        _row('Esperado na gaveta', Text(formatMoney(s.expected), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: EngColors.green))),
        const SizedBox(height: 8),
        const Text('Outros meios (Pix, cartão, transferência e a prazo) não entram na gaveta: ficam no pagamento de cada pedido.',
            style: TextStyle(color: EngColors.muted, fontSize: 13)),
        if (EngScope.of(context).me.can('orders.pickup.view'))
          Align(alignment: Alignment.centerLeft, child: TextButton(
              onPressed: () {
                if (!EngTabs.open(context, 'pedidos')) pushScreen(context, 'Pedidos', const OrdersScreen());
              },
              child: const Text('Registrar recebimento num pedido'))),
        const SizedBox(height: 16),
        const Text('Fechamento', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
        const Text('Conte o dinheiro da gaveta. A diferença fica registrada e vai para conferência.',
            style: TextStyle(color: EngColors.muted, fontSize: 13)),
        TextField(controller: _counted, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Valor contado (R\$) *')),
        TextField(controller: _just, decoration: const InputDecoration(labelText: 'Justificativa (se houver diferença)')),
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _busy ? null : () => _run(() async {
            final c = await api.closeCash(id: s.id, version: s.version, idempotencyKey: _key, counted: _counted.text, justification: _just.text);
            setState(() {
              _s = null;
              _closedMessage = 'Caixa fechado: esperado ${formatMoney(c.expected)}, contado ${formatMoney(c.counted)}, '
                  'diferença ${formatMoney(c.difference)}. Enviado para conferência.';
            });
          }),
          child: const Text('Fechar e enviar para conferência'),
        ),
      ],
    ]);
  }
}

const _methodLabels = {
  'CASH': 'Dinheiro', 'PIX': 'Pix', 'DEBIT': 'Débito', 'CREDIT': 'Crédito', 'BANK_TRANSFER': 'Transferência', 'ON_ACCOUNT': 'A prazo',
};
const _paymentStateLabels = {'PENDING': 'aguardando conferência', 'CONFIRMED': 'confirmado', 'REJECTED': 'recusado', 'REVERSED': 'estornado'};

/// Comprovante do pedido (não fiscal) para mostrar ao cliente: tudo vem do servidor — itens, total, pagamentos,
/// troco e situação da retirada. Sem permissão de ver pagamentos, mostra só o pedido.
class OrderReceiptScreen extends StatefulWidget {
  const OrderReceiptScreen({super.key, required this.id});
  final String id;
  @override
  State<OrderReceiptScreen> createState() => _OrderReceiptScreenState();
}

class _OrderReceiptScreenState extends State<OrderReceiptScreen> {
  OrderInfo? _o;
  List<PaymentInfo>? _payments;
  ApiException? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_o == null && _error == null) _load();
  }

  Future<void> _load() async {
    final s = EngScope.of(context);
    setState(() => _error = null);
    try {
      final o = await s.api.order(widget.id);
      final pays = s.me.can('payments.view') ? await s.api.orderPayments(widget.id) : null;
      if (mounted) {
        setState(() {
          _o = o;
          _payments = pays;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    Widget body;
    if (_error != null) {
      body = _error!.isForbidden || _error!.status == 404
          ? const ForbiddenStateView()
          : ErrorStateView(message: _error!.message, requestId: _error!.requestId, offline: _error!.isNetwork, onRetry: _load);
    } else if (o == null) {
      body = const LoadingState();
    } else {
      const muted = TextStyle(color: EngColors.muted, fontSize: 12);
      body = ListView(padding: const EdgeInsets.all(16), children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const EngBrand(height: 40),
                  const SizedBox(height: 8),
                  Text(engBrandLegalName, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (o.branch != null) Text('Unidade ${o.branch}', textAlign: TextAlign.center, style: muted),
                  const Divider(height: 24),
                  Text('Pedido #${o.number}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  _row('Cliente', Text(o.customerName)),
                  if (o.createdAt != null) _row('Data', Text(formatDateTime(DateTime.parse(o.createdAt!)))),
                  _row('Atendido por', Text(o.createdByName)),
                  const Divider(height: 24),
                  for (final l in o.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Row(children: [
                        Expanded(child: Text('${l.productName}\n${formatQty(l.quantity, l.unit)} × ${formatMoney(l.unitPrice)}')),
                        Text(formatMoney(l.net)),
                      ]),
                    ),
                  const Divider(height: 24),
                  _row('Total', Text(formatMoney(o.total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18))),
                  for (final p in _payments ?? const <PaymentInfo>[])
                    if (p.state != 'REJECTED')
                      _row(
                          _methodLabels[p.method] ?? p.method,
                          Text('${formatMoney(p.amount)} (${_paymentStateLabels[p.state] ?? p.state})'
                              '${p.presentedCash != null ? ' · recebido ${formatMoney(p.presentedCash)}, troco ${formatMoney(p.changeGiven)}' : ''}')),
                  _row('Pago', Text(formatMoney(o.paid))),
                  if (o.pending != '0.00')
                    _row('Aguardando', Text(formatMoney(o.pending), style: const TextStyle(color: EngColors.warning))),
                  if (o.owes) _row('Falta pagar', Text(formatMoney(o.balanceDue), style: const TextStyle(color: EngColors.warning))),
                  _row('Retirada', Text(o.state == 'FULFILLED' ? 'Concluída' : orderStateLabels[o.state] ?? o.state)),
                  const SizedBox(height: 16),
                  const Text('Comprovante de pedido — não é documento fiscal.', textAlign: TextAlign.center, style: muted),
                ]),
              ),
            ),
          ),
        ),
      ]);
    }
    return Scaffold(appBar: AppBar(title: const Text('Comprovante')), body: EngReadableWidth(child: body));
  }
}

const discountStateNames = {'PENDING': 'Aguardando aprovação', 'APPROVED': 'Aprovado', 'REJECTED': 'Recusado', 'WITHDRAWN': 'Desistiu'};

/// ORD-06 — desconto acima da alçada: pedir (antes de receber), acompanhar e desistir. Quem decide é outra pessoa com
/// alçada (site ou app Patrão). Dentro da alçada de quem pede, o servidor aplica na hora.
class DiscountBox extends StatefulWidget {
  const DiscountBox({super.key, required this.order, required this.onChanged});
  final OrderInfo order;
  final Future<void> Function() onChanged;
  @override
  State<DiscountBox> createState() => _DiscountBoxState();
}

class _DiscountBoxState extends State<DiscountBox> {
  List<Map<String, dynamic>> _items = const [];
  bool _busy = false;
  int _loadedVersion = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadedVersion != widget.order.version) _load();
  }

  @override
  void didUpdateWidget(DiscountBox old) {
    super.didUpdateWidget(old);
    if (old.order.version != widget.order.version) _load();
  }

  Future<void> _load() async {
    _loadedVersion = widget.order.version;
    try {
      final r = await EngScope.of(context).api.getJson('/api/v1/orders/${widget.order.id}/discount-requests');
      if (mounted) setState(() => _items = [for (final i in (r['items'] as List? ?? const [])) i as Map<String, dynamic>]);
    } on ApiException {
      // Sem acesso à lista: a seção some; o pedido continua utilizável.
    }
  }

  bool get _editable {
    final o = widget.order;
    return (o.state == 'CONFIRMED' || o.state == 'READY') && o.paid == '0.00' && o.pending == '0.00' &&
        o.lines.every((l) => l.fulfilled == '0' && l.cancelled == '0');
  }

  Future<void> _post(String path, Object? body, String ok) async {
    final api = EngScope.of(context).api;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await api.sendJson('POST', path, body);
      messenger.showSnackBar(SnackBar(content: Text(ok)));
      await widget.onChanged();
      await _load();
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _ask() async {
    final o = widget.order;
    final ctrls = {for (final l in o.lines) l.lineNo: TextEditingController()};
    final reason = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (d) => AlertDialog(
      title: const Text('Pedir desconto'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Acima da sua alçada, outra pessoa precisa aprovar antes de receber.', style: TextStyle(color: EngColors.muted)),
        for (final l in o.lines)
          TextField(controller: ctrls[l.lineNo], keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: '${l.productName}: desconto final (R\$)',
                  helperText: 'Valor ${formatMoney(l.gross)} · atual ${formatMoney(l.discount)}')),
        TextField(controller: reason, decoration: const InputDecoration(labelText: 'Motivo *')),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Voltar')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enviar')),
      ],
    ));
    if (ok != true || !mounted) return;
    await _post('/api/v1/orders/${o.id}/discount-requests', {
      'lines': [for (final e in ctrls.entries) if (e.value.text.trim().isNotEmpty) {'line_no': e.key, 'discount': decimalText(e.value.text)}],
      'reason': reason.text.trim(),
    }, 'Pedido de desconto enviado.');
  }

  @override
  Widget build(BuildContext context) {
    final me = EngScope.of(context).me;
    final pending = _items.where((i) => i['state'] == 'PENDING').toList();
    final type = widget.order.type == 'DELIVERY' ? 'orders.delivery' : 'orders.pickup';
    final canAsk = _editable && pending.isEmpty && me.can('$type.create');
    if (_items.isEmpty && !canAsk) return const SizedBox.shrink();
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Desconto', style: TextStyle(fontWeight: FontWeight.w600)),
      for (final d in _items.take(3))
        Semantics(liveRegion: d['state'] == 'PENDING', child: Padding(padding: const EdgeInsets.only(top: 6), child: Text(
            'De ${formatMoney(d['current_discount'] as String?)} para ${formatMoney(d['requested_total'] as String?)} · '
            '${discountStateNames[d['state']] ?? d['state']}${d['decision_note'] != null ? ' (${d['decision_note']})' : ''}'))),
      if (pending.isNotEmpty && pending.first['requested_by_me'] == true)
        TextButton(onPressed: _busy ? null : () => _post('/api/v1/discount-requests/${pending.first['id']}/withdrawal', null,
            'Pedido de desconto retirado.'), child: const Text('Desistir do pedido de desconto')),
      if (canAsk) OutlinedButton(onPressed: _busy ? null : _ask, child: const Text('Pedir desconto')),
    ])));
  }
}
