import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:logger/logger.dart';
import '../../domain/entities/signaling.dart';
import '../models/call_models.dart';

class OdooBusDatasource {
  final String baseUrl;      // 'https://erp-staging.fix.glass'
  final String sessionCookie; // 'session_id=<value>'

  // Derive wss URL: https://x -> wss://x/websocket
  String get _wsUrl =>
      '${baseUrl.replaceFirst('https://', 'wss://').replaceFirst('http://', 'ws://')}/websocket';

  WebSocket? _ws;
  StreamSubscription? _wsSub;
  final _controller = StreamController<BusEvent>.broadcast();
  final _log = Logger(printer: PrettyPrinter(methodCount: 0));

  int _lastBusId = 0;
  final Set<int> _seenIds = {};
  bool _intentionalClose = false;
  bool _isConnecting = false;
  int _reconnectAttempt = 0;
  Timer? _reconnectTimer;
  Timer? _resubscribeTimer;
  Timer? _httpPollTimer;

  static const Duration _resubscribeTimeout = Duration(seconds: 60);
  static const Duration _httpPollInterval = Duration(seconds: 5);

  OdooBusDatasource({required this.baseUrl, required this.sessionCookie});

  Stream<BusEvent> get events => _controller.stream;

  Future<void> connect() async {
    _intentionalClose = false;
    await _connect();
  }

  Future<void> _connect() async {
    if (_isConnecting || _intentionalClose || _controller.isClosed) return;
    _isConnecting = true;

    try {
      // Step 1: peek_notifications via HTTP to get the correct lastBusId
      // This is required before opening the WebSocket (matches reference project flow)
      await _peekNotifications();

      // Step 2: Open WebSocket using dart:io directly (more reliable on Android)
      _log.i('[Bus] Connecting to $_wsUrl (lastBusId: $_lastBusId)');
      _ws = await WebSocket.connect(
        _wsUrl,
        headers: {'Cookie': sessionCookie},
      );
      _log.i('[Bus] Connected ✓');

      _reconnectAttempt = 0;
      _reconnectTimer?.cancel();

      // Step 3: Subscribe
      _sendSubscribe();

      // Step 4: Send update_presence (keeps session alive on Odoo side)
      _sendUpdatePresence();

      // Step 5: Re-subscribe every 60s
      _resubscribeTimer?.cancel();
      _resubscribeTimer = Timer.periodic(_resubscribeTimeout, (_) {
        if (_ws != null && !_intentionalClose) {
          _log.d('[Bus] Re-subscribing (60s keepalive)');
          _sendSubscribe();
        }
      });

      // Step 6: HTTP longpoll fallback every 5s
      // Odoo staging may not push via WebSocket (gevent worker not running).
      // The Odoo web client uses this same fallback automatically.
      _startHttpPollFallback();

      // Step 7: Listen on WebSocket (primary)
      int frameCount = 0;
      _wsSub = _ws!.listen(
        (data) {
          frameCount++;
          _log.d('[Bus] Frame #$frameCount received');
          _onMessage(data);
        },
        onError: (e) {
          _log.e('[Bus] Error: $e');
          _stopSocket();
          _scheduleReconnect();
        },
        onDone: () {
          _log.w('[Bus] Closed — intentional: $_intentionalClose');
          _stopSocket();
          if (!_intentionalClose) _scheduleReconnect();
        },
        cancelOnError: false,
      );
    } catch (e) {
      _log.e('[Bus] Connect failed: $e');
      _stopSocket();
      _scheduleReconnect();
    } finally {
      _isConnecting = false;
    }
  }

  /// POST /websocket/peek_notifications — gets lastBusId and any missed events.
  Future<void> _peekNotifications() async {
    try {
      final url = Uri.parse('$baseUrl/websocket/peek_notifications');
      final client = HttpClient();
      final request = await client.postUrl(url);
      request.headers.set('Content-Type', 'application/json');
      request.headers.set('Cookie', sessionCookie);
      request.write(jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'call',
        'params': {
          'channels': [],
          'last': _lastBusId,
          'is_first_poll': _lastBusId == 0,
        },
      }));
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      client.close();

      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final result = decoded['result'] as Map<String, dynamic>?;
      final notifications = result?['notifications'] as List? ?? [];
      for (final n in notifications) {
        final id = n['id'];
        if (id is int && id > _lastBusId) _lastBusId = id;
      }
      _log.i('[Bus] peek_notifications OK — lastBusId: $_lastBusId, missed: ${notifications.length}');
    } catch (e) {
      _log.w('[Bus] peek_notifications failed (non-fatal): $e');
      // Non-fatal — continue with _lastBusId = 0
    }
  }

  void _onMessage(dynamic raw) {
    if (_controller.isClosed) return;
    _log.d('[Bus] Raw frame type:${raw.runtimeType} length:${raw is String ? raw.length : (raw as List).length}');
    _log.d('[Bus] Raw preview: ${raw is String ? raw.substring(0, raw.length.clamp(0, 300)) : raw.toString().substring(0, raw.toString().length.clamp(0, 300))}');
    try {
      // Odoo may send frames as String or List<int> (binary)
      final String text = raw is String ? raw : utf8.decode(raw as List<int>);
      final frames = jsonDecode(text) as List<dynamic>;
      for (final frame in frames) {
        final n = frame as Map<String, dynamic>;
        final event = BusEventModel.fromNotification(n);
        if (event.notificationId > _lastBusId) _lastBusId = event.notificationId;
        if (_seenIds.contains(event.notificationId)) continue; // dedup
        _seenIds.add(event.notificationId);
        _log.d('[Bus] ← id:${event.notificationId} type:${event.type.name}\n${jsonEncode(event.payload)}');
        _controller.add(event);
      }
    } catch (e) {
      _log.w('[Bus] Parse error: $e\nraw: $raw');
    }
  }

  void _sendSubscribe() {
    if (_ws == null) return;
    final frame = jsonEncode({
      'event_name': 'subscribe',
      'data': {'channels': [], 'last': _lastBusId},
    });
    _ws!.add(frame);
    _log.i('[Bus] Subscribe sent — last: $_lastBusId');
  }

  void _sendUpdatePresence() {
    if (_ws == null) return;
    _ws!.add(jsonEncode({
      'event_name': 'update_presence',
      'data': {'inactivity_period': 0, 'im_status_ids_by_model': {}},
    }));
  }

  void _scheduleReconnect() {
    if (_intentionalClose || _controller.isClosed) return;
    _reconnectTimer?.cancel();
    final capSec = min(60, (2 * pow(2, _reconnectAttempt)).toInt());
    _reconnectAttempt++;
    final jitterMs = Random().nextInt(capSec * 1000 + 1);
    _log.i('[Bus] Reconnecting in ${jitterMs}ms (attempt $_reconnectAttempt)');
    _reconnectTimer = Timer(Duration(milliseconds: jitterMs), () {
      if (!_intentionalClose) _connect();
    });
  }

  /// HTTP longpoll fallback — polls /websocket/peek_notifications every 5s.
  /// Required because Odoo staging may not push via WebSocket
  /// (gevent bus worker not running). The Odoo web client uses this same fallback.
  void _startHttpPollFallback() {
    _httpPollTimer?.cancel();
    _httpPollTimer = Timer.periodic(_httpPollInterval, (_) async {
      if (_intentionalClose || _controller.isClosed) return;
      try {
        final url = Uri.parse('$baseUrl/websocket/peek_notifications');
        final client = HttpClient();
        final request = await client.postUrl(url);
        request.headers.set('Content-Type', 'application/json');
        request.headers.set('Cookie', sessionCookie);
        request.write(jsonEncode({
          'jsonrpc': '2.0', 'id': 1, 'method': 'call',
          'params': {'channels': [], 'last': _lastBusId, 'is_first_poll': false},
        }));
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();
        client.close();

        final decoded = jsonDecode(body) as Map<String, dynamic>;
        final notifications = (decoded['result'] as Map<String, dynamic>?)?['notifications'] as List? ?? [];

        if (notifications.isNotEmpty) {
          _log.d('[Bus] HTTP poll got ${notifications.length} events');
          for (final n in notifications) {
            final notification = n as Map<String, dynamic>;
            final event = BusEventModel.fromNotification(notification);
            if (event.notificationId > _lastBusId) _lastBusId = event.notificationId;
            if (_seenIds.contains(event.notificationId)) continue; // dedup
            _seenIds.add(event.notificationId);
            _log.d('[Bus] HTTP ← id:${event.notificationId} type:${event.type.name}');
            _controller.add(event);
          }
        }
      } catch (e) {
        _log.w('[Bus] HTTP poll error: $e');
      }
    });
  }

  void _stopSocket() {
    _resubscribeTimer?.cancel();
    _resubscribeTimer = null;
    _httpPollTimer?.cancel();
    _httpPollTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    _ws?.close();
    _ws = null;
    // Keep only recent ids to avoid unbounded growth; trim to last 500
    if (_seenIds.length > 500) _seenIds.clear();
  }

  void disconnect() {
    _log.i('[Bus] Disconnecting');
    _intentionalClose = true;
    _reconnectTimer?.cancel();
    _stopSocket();
  }

  void dispose() {
    disconnect();
    _controller.close();
  }
}
