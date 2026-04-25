import 'dart:convert';
import '../../domain/entities/call_results.dart';
import '../../domain/entities/channel_member.dart';
import '../../domain/entities/ice_server.dart';
import '../../domain/entities/partner.dart';
import '../../domain/entities/rtc_session.dart';
import '../../domain/entities/signaling.dart';

class IceServerModel {
  static IceServer fromJson(Map<String, dynamic> j) => IceServer(
        urls: j['urls'],
        username: j['username'] as String?,
        credential: j['credential'] as String?,
      );

  /// Returns fallback Google STUN servers when server returns empty list.
  static List<IceServer> fromJsonListOrFallback(List<dynamic>? list) {
    if (list != null && list.isNotEmpty) {
      return list.map((e) => fromJson(e as Map<String, dynamic>)).toList();
    }
    return const [
      IceServer(urls: ['stun:stun1.l.google.com:19302', 'stun:stun2.l.google.com:19302']),
    ];
  }
}

class RtcSessionModel {
  /// Real shape: {"id": 33344, "channelMember": 20726}
  /// State flags are NOT present — null until bus/data-channel update.
  static RtcSession fromJson(Map<String, dynamic> j) => RtcSession(
        id: j['id'] as int,
        channelMemberId: j['channelMember'] as int,
      );

  /// Applies update_and_broadcast payload (camelCase) to existing session.
  static RtcSession applyStateUpdate(RtcSession session, Map<String, dynamic> j) =>
      session.copyWith(
        isCameraOn: j['isCameraOn'] as bool?,
        isSelfMuted: j['isSelfMuted'] as bool?,
        isDeaf: j['isDeaf'] as bool?,
        isScreenSharingOn: j['isScreenSharingOn'] as bool?,
      );

  /// Applies data-channel info event payload to existing session.
  static RtcSession applyInfoEvent(RtcSession session, Map<String, dynamic> j) =>
      session.copyWith(
        isCameraOn: j['isCameraOn'] as bool?,
        isSelfMuted: j['isSelfMuted'] as bool?,
        isDeaf: j['isDeaf'] as bool?,
        isScreenSharingOn: j['isScreenSharingOn'] as bool?,
        isTalking: j['isTalking'] as bool?,
      );
}

class ChannelMemberModel {
  /// Real shape: {"id": 20726, "persona": {"id": 313666, "type": "partner"},
  ///              "thread": {"id": 8747, "model": "discuss.channel"}}
  static ChannelMember fromJson(Map<String, dynamic> j) {
    final p = j['persona'] as Map<String, dynamic>;
    final t = j['thread'] as Map<String, dynamic>;
    return ChannelMember(
      id: j['id'] as int,
      persona: PersonaRef(id: p['id'] as int, type: p['type'] as String),
      thread: ThreadRef(id: t['id'] as int, model: t['model'] as String),
    );
  }
}

class PartnerModel {
  /// Real shape: {"id": 313666, "im_status": "online", "isTechnicianUser": true, "name": "Rhodri Thomas"}
  static Partner fromJson(Map<String, dynamic> j) => Partner(
        id: j['id'] as int,
        name: j['name'] as String? ?? '',
        imStatus: j['im_status'] as String? ?? 'offline',
        isTechnicianUser: j['isTechnicianUser'] as bool? ?? false,
      );
}

class JoinCallResultModel {
  /// Parses the full join_call result.
  /// selfSession is a bare int: result['Rtc']['selfSession'] as int
  /// discuss.channel.rtc.session is a List, not a Map keyed by id.
  static JoinCallResult fromJson(Map<String, dynamic> result) {
    final rtc = result['Rtc'] as Map<String, dynamic>;

    final selfSessionId = rtc['selfSession'] as int;

    final iceServers = IceServerModel.fromJsonListOrFallback(
      rtc['iceServers'] as List<dynamic>?,
    );

    final serverInfo = rtc['serverInfo'] as Map<String, dynamic>?;

    final sessions = (result['discuss.channel.rtc.session'] as List<dynamic>? ?? [])
        .map((e) => RtcSessionModel.fromJson(e as Map<String, dynamic>))
        .toList();

    final members = (result['discuss.channel.member'] as List<dynamic>? ?? [])
        .map((e) => ChannelMemberModel.fromJson(e as Map<String, dynamic>))
        .toList();

    final partners = (result['res.partner'] as List<dynamic>? ?? [])
        .map((e) => PartnerModel.fromJson(e as Map<String, dynamic>))
        .toList();

    return JoinCallResult(
      selfSessionId: selfSessionId,
      iceServers: iceServers,
      serverInfo: serverInfo,
      sessions: sessions,
      members: members,
      partners: partners,
    );
  }
}

class PingResultModel {
  /// Parses ping response.
  /// rtcSessions always has both ADD and DELETE commands (DELETE may be empty).
  static PingResult fromJson(Map<String, dynamic> result) {
    final channelList = result['discuss.channel'] as List<dynamic>? ?? [];
    var activeSessions = <int>[];
    var removedSessions = <int>[];

    if (channelList.isNotEmpty) {
      final channel = channelList.first as Map<String, dynamic>;
      final commands = channel['rtcSessions'] as List<dynamic>? ?? [];
      for (final cmd in commands) {
        final command = cmd as List<dynamic>;
        final op = command[0] as String;
        final ids = (command[1] as List<dynamic>).cast<int>();
        if (op == 'ADD') activeSessions = ids;
        if (op == 'DELETE') removedSessions = ids;
      }
    }

    final members = (result['discuss.channel.member'] as List<dynamic>? ?? [])
        .map((e) => ChannelMemberModel.fromJson(e as Map<String, dynamic>))
        .toList();

    final partners = (result['res.partner'] as List<dynamic>? ?? [])
        .map((e) => PartnerModel.fromJson(e as Map<String, dynamic>))
        .toList();

    return PingResult(
      activeSessions: activeSessions,
      removedSessions: removedSessions,
      members: members,
      partners: partners,
    );
  }
}

class BusEventModel {
  static const _typeMap = {
    'discuss.channel.rtc.session/peer_notification': BusEventType.peerNotification,
    'discuss.channel.rtc.session/update_and_broadcast': BusEventType.updateAndBroadcast,
    'discuss.channel.rtc.session/ended': BusEventType.sessionEnded,
    'discuss.channel.rtc.session/sfu_hot_swap': BusEventType.sfuHotSwap,
    'discuss.channel/rtc_sessions_update': BusEventType.rtcSessionsUpdate,
    'mail.record/insert': BusEventType.mailRecordInsert,
  };

  /// Parses a single notification from the bus frame array.
  /// Frame: [{"id": 12345, "message": {"type": "...", "payload": {...}}}]
  static BusEvent fromNotification(Map<String, dynamic> notification) {
    final message = notification['message'] as Map<String, dynamic>;
    final type = _typeMap[message['type'] as String] ?? BusEventType.unknown;
    return BusEvent(
      notificationId: notification['id'] as int,
      type: type,
      payload: message['payload'] as Map<String, dynamic>? ?? {},
    );
  }

  /// Parses the peer_notification payload.
  /// notifications field contains JSON-encoded strings.
  static List<Map<String, dynamic>> parsePeerNotifications(Map<String, dynamic> payload) {
    final raw = payload['notifications'] as List<dynamic>;
    return raw.map((n) {
      final content = n is String ? jsonDecode(n) as Map<String, dynamic> : n as Map<String, dynamic>;
      return content;
    }).toList();
  }
}
