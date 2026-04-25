import '../entities/call_results.dart';
import '../entities/signaling.dart';

abstract class CallRepository {
  /// POST /mail/rtc/channel/join_call
  Future<JoinCallResult> joinCall(int channelId, {bool camera = false});

  /// POST /mail/rtc/channel/leave_call
  Future<void> leaveCall(int channelId);

  /// POST /mail/rtc/session/notify_call_members
  /// Accepts multiple notifications batched in one request.
  Future<void> sendPeerNotifications(List<PeerNotification> notifications);

  /// POST /mail/rtc/session/update_and_broadcast
  Future<void> updateSession(int sessionId, UpdateSessionValues values);

  /// POST /discuss/channel/ping
  Future<PingResult> ping(int channelId, int rtcSessionId, List<int> checkSessionIds);

  /// WebSocket bus stream — emits parsed BusEvents
  Stream<BusEvent> get busEvents;

  /// Connect WebSocket and send subscribe frame (must be called before joinCall)
  Future<void> connectBus();

  /// Disconnect WebSocket
  void disconnectBus();
}
