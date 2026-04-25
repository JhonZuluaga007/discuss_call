import 'package:equatable/equatable.dart';
import 'channel_member.dart';
import 'ice_server.dart';
import 'partner.dart';
import 'rtc_session.dart';

/// Result of POST /mail/rtc/channel/join_call
/// selfSessionId is a bare int — result['Rtc']['selfSession'] as int
class JoinCallResult extends Equatable {
  final int selfSessionId;
  final List<IceServer> iceServers;
  final Map<String, dynamic>? serverInfo; // null = P2P; populated = SFU
  final List<RtcSession> sessions;
  final List<ChannelMember> members;
  final List<Partner> partners;

  const JoinCallResult({
    required this.selfSessionId,
    required this.iceServers,
    this.serverInfo,
    required this.sessions,
    required this.members,
    required this.partners,
  });

  @override
  List<Object?> get props => [selfSessionId, iceServers, serverInfo, sessions, members, partners];
}

/// Result of POST /discuss/channel/ping
class PingResult extends Equatable {
  final List<int> activeSessions;  // from ADD command
  final List<int> removedSessions; // from DELETE command
  final List<ChannelMember> members;
  final List<Partner> partners;

  const PingResult({
    required this.activeSessions,
    required this.removedSessions,
    required this.members,
    required this.partners,
  });

  @override
  List<Object> get props => [activeSessions, removedSessions, members, partners];
}
