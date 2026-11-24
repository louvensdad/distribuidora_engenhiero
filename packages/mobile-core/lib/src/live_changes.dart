import 'dart:async';
import 'package:engenheiro_api/engenheiro_api.dart';
import 'package:material_ui/material_ui.dart';

/// Atualização automática (ADR-033): enquanto houver tela "ao vivo" aberta e o app estiver em primeiro plano, consulta
/// a marca de alteração da empresa a cada 3 s. A marca não diz o que mudou; quando muda, cada tela recarrega os próprios
/// dados pelos endpoints de sempre (mesma autorização). Falha de rede só adia: a tela continua com o que mostrava.
class LiveChanges with WidgetsBindingObserver {
  LiveChanges._(this.api);
  static const interval = Duration(seconds: 3);
  static final _byClient = Expando<LiveChanges>();

  /// Um vigia por cliente da API (por sessão): trocar de conta troca o vigia.
  static LiveChanges of(ApiClient api) => _byClient[api] ??= LiveChanges._(api);

  final ApiClient api;
  final _listeners = <VoidCallback>{};
  Timer? _timer;
  String? _mark;
  bool _inFlight = false;
  bool _foreground = true;

  VoidCallback subscribe(VoidCallback onChange) {
    _listeners.add(onChange);
    if (_timer == null) {
      WidgetsBinding.instance.addObserver(this);
      _timer = Timer.periodic(interval, (_) => _poll());
      _poll();
    }
    return () {
      _listeners.remove(onChange);
      if (_listeners.isEmpty) {
        _timer?.cancel();
        _timer = null;
        _mark = null;
        WidgetsBinding.instance.removeObserver(this);
      }
    };
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _poll(); // voltou ao app: confere na hora
  }

  Future<void> _poll() async {
    if (_inFlight || !_foreground) return;
    _inFlight = true;
    try {
      final r = await api.getJson('/api/v1/changes');
      final m = r['watermark'] as String?;
      final changed = _mark != null && m != null && m != _mark;
      _mark = m ?? _mark;
      if (changed) {
        for (final l in List.of(_listeners)) {
          l();
        }
      }
    } on ApiException {
      // sem conexão ou sessão expirada: tenta de novo na próxima volta
    } finally {
      _inFlight = false;
    }
  }
}
