import 'package:equatable/equatable.dart';

/// Signaling event sent via POST /mail/rtc/session/notify_call_members
/// Wire format: [senderSessionId, [targetIds], jsonEncodedContent]
/// Multiple can be batched in one request (confirmed from real traffic).
class PeerNotification extends Equatable {
  final int senderSessionId;
  final List<int> targetSessionIds;
  final String event; // 'offer' | 'answer' | 'ice-candidate' | 'info' | 'disconnect'
  final int channelId;
  final Map<String, dynamic> payload;

  const PeerNotification({
    required this.senderSessionId,
    required this.targetSessionIds,
    required this.event,
    required this.channelId,
    required this.payload,
  });

  @override
  List<Object> get props => [senderSessionId, targetSessionIds, event, channelId, payload];
}

/// Values for POST /mail/rtc/session/update_and_broadcast
/// Request uses snake_case: is_muted, is_camera_on, is_deaf, is_screen_sharing_on
class UpdateSessionValues {
  final bool? isCameraOn;
  final bool? isMuted; // sent as "is_muted" on wire
  final bool? isDeaf;
  final bool? isScreenSharingOn;

  const UpdateSessionValues({
    this.isCameraOn,
    this.isMuted,
    this.isDeaf,
    this.isScreenSharingOn,
  });

  Map<String, dynamic> toJson() => {
        if (isCameraOn != null) 'is_camera_on': isCameraOn,
        if (isMuted != null) 'is_muted': isMuted,
        if (isDeaf != null) 'is_deaf': isDeaf,
        if (isScreenSharingOn != null) 'is_screen_sharing_on': isScreenSharingOn,
      };
}

/// Bus event types received via WebSocket
enum BusEventType {
  peerNotification,    // discuss.channel.rtc.session/peer_notification
  updateAndBroadcast,  // discuss.channel.rtc.session/update_and_broadcast
  sessionEnded,        // discuss.channel.rtc.session/ended
  sfuHotSwap,          // discuss.channel.rtc.session/sfu_hot_swap
  rtcSessionsUpdate,   // discuss.channel/rtc_sessions_update
  mailRecordInsert,    // mail.record/insert (rtcInvitingSession — in-app ringing)
  unknown,
}

/// Parsed bus event from WebSocket frame
/// Frame shape: [{"id": 12345, "message": {"type": "...", "payload": {...}}}]
class BusEvent extends Equatable {
  final int notificationId;
  final BusEventType type;
  final Map<String, dynamic> payload;

  const BusEvent({
    required this.notificationId,
    required this.type,
    required this.payload,
  });

  @override
  List<Object> get props => [notificationId, type, payload];
}
