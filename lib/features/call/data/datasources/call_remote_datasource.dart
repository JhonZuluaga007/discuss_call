import 'dart:convert';
import 'package:flutter_application_1/core/network/odoo_rpc_client.dart';
import '../models/call_models.dart';
import '../../domain/entities/call_results.dart';
import '../../domain/entities/signaling.dart';

class CallRemoteDatasource {
  final OdooRpcClient _rpc;
  const CallRemoteDatasource(this._rpc);

  /// POST /mail/rtc/channel/join_call
  Future<JoinCallResult> joinCall(int channelId, {bool camera = false, List<int> checkSessionIds = const []}) async {
    final result = await _rpc.call('/mail/rtc/channel/join_call', {
      'channel_id': channelId,
      'camera': camera,
      'check_rtc_session_ids': checkSessionIds,
    });
    return JoinCallResultModel.fromJson(result as Map<String, dynamic>);
  }

  /// POST /mail/rtc/channel/leave_call
  Future<void> leaveCall(int channelId) async {
    await _rpc.call('/mail/rtc/channel/leave_call', {'channel_id': channelId});
  }

  /// POST /mail/rtc/session/notify_call_members
  /// Batches multiple notifications in a single request.
  Future<void> sendPeerNotifications(List<PeerNotification> notifications) async {
    await _rpc.call('/mail/rtc/session/notify_call_members', {
      'peer_notifications': notifications
          .map((n) => [
                n.senderSessionId,
                n.targetSessionIds,
                jsonEncode({
                  'event': n.event,
                  'channelId': n.channelId,
                  'payload': n.payload,
                }),
              ])
          .toList(),
    });
  }

  /// POST /mail/rtc/session/update_and_broadcast
  Future<void> updateSession(int sessionId, UpdateSessionValues values) async {
    await _rpc.call('/mail/rtc/session/update_and_broadcast', {
      'session_id': sessionId,
      'values': values.toJson(),
    });
  }

  /// POST /discuss/channel/ping
  Future<PingResult> ping(int channelId, int rtcSessionId, List<int> checkSessionIds) async {
    final result = await _rpc.call('/discuss/channel/ping', {
      'channel_id': channelId,
      'rtc_session_id': rtcSessionId,
      'check_rtc_session_ids': checkSessionIds,
    });
    return PingResultModel.fromJson(result as Map<String, dynamic>);
  }
}
