import 'package:equatable/equatable.dart';

/// Represents a discuss.channel.rtc.session record.
/// State flags (isCameraOn, isSelfMuted, etc.) are NOT present in join/ping
/// responses — they arrive via bus update_and_broadcast or data channel info events.
class RtcSession extends Equatable {
  final int id;
  final int channelMemberId; // bare int from "channelMember" field

  // Remote state — null until first update_and_broadcast or info event
  final bool? isCameraOn;
  final bool? isSelfMuted;
  final bool? isDeaf;
  final bool? isScreenSharingOn;
  final bool? isTalking;

  const RtcSession({
    required this.id,
    required this.channelMemberId,
    this.isCameraOn,
    this.isSelfMuted,
    this.isDeaf,
    this.isScreenSharingOn,
    this.isTalking,
  });

  RtcSession copyWith({
    bool? isCameraOn,
    bool? isSelfMuted,
    bool? isDeaf,
    bool? isScreenSharingOn,
    bool? isTalking,
  }) =>
      RtcSession(
        id: id,
        channelMemberId: channelMemberId,
        isCameraOn: isCameraOn ?? this.isCameraOn,
        isSelfMuted: isSelfMuted ?? this.isSelfMuted,
        isDeaf: isDeaf ?? this.isDeaf,
        isScreenSharingOn: isScreenSharingOn ?? this.isScreenSharingOn,
        isTalking: isTalking ?? this.isTalking,
      );

  @override
  List<Object?> get props => [id, channelMemberId, isCameraOn, isSelfMuted, isDeaf, isScreenSharingOn, isTalking];
}
