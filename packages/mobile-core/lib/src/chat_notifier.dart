import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Aviso com som e vibração de mensagem nova no chat (ADR-052). Notificação local do Android: funciona com o app
/// aberto ou em segundo plano (processo vivo). Com o app fechado/aparelho dormindo precisa de push (Firebase),
/// provedor ainda NÃO CONFIGURADO. Falha do plugin nunca derruba o app (só não avisa).
class ChatNotifier {
  ChatNotifier._();
  static final instance = ChatNotifier._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  Future<void>? _starting;

  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> _start() => _starting ??= () async {
        if (!_supported) return;
        try {
          await _plugin.initialize(
              const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
          await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission();
          _ready = true;
        } catch (_) {
          _ready = false;
        }
      }();

  bool _alive = false;

  /// Mantém o app acordado em segundo plano com um aviso fixo e silencioso ("Engenheiro conectado"). Sem isso o
  /// Android congela o processo assim que o app sai da tela e a checagem do chat para (ADR-052). Precisa ser chamado
  /// com o app na tela (o Android não deixa iniciar serviço em primeiro plano a partir do segundo plano).
  Future<void> keepAlive() async {
    await _start();
    if (!_ready || _alive) return;
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.startForegroundService(
            50,
            'Engenheiro conectado',
            'Avisa com som quando chegar mensagem ou pedido no chat',
            notificationDetails: const AndroidNotificationDetails(
              'chat_conexao',
              'Conexão do chat',
              channelDescription: 'Aviso fixo que mantém o chat recebendo mensagens com o app em segundo plano',
              importance: Importance.low,
              priority: Priority.low,
              playSound: false,
              enableVibration: false,
              ongoing: true,
              showWhen: false,
            ),
            foregroundServiceTypes: {AndroidServiceForegroundType.foregroundServiceTypeSpecialUse},
          );
      _alive = true;
    } catch (_) {
      _alive = false;
    }
  }

  /// Ao sair da conta: some o aviso fixo e o app volta a poder dormir.
  Future<void> release() async {
    if (!_alive) return;
    _alive = false;
    try {
      await _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.stopForegroundService();
    } catch (_) {}
  }

  /// Pede a permissão de notificação logo ao entrar (Android 13+), para o primeiro aviso já tocar.
  Future<void> prepare() => _start();

  Future<void> notify({required String title, required String body}) async {
    await _start();
    if (!_ready) return;
    try {
      await _plugin.show(
        51,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'chat_mensagens',
            'Mensagens do chat',
            channelDescription: 'Aviso com som quando chega mensagem ou pedido no chat',
            importance: Importance.high,
            priority: Priority.high,
            playSound: true,
            enableVibration: true,
            category: AndroidNotificationCategory.message,
          ),
        ),
      );
    } catch (_) {
      // Sem permissão ou plugin indisponível: o número no ícone continua avisando.
    }
  }
}
