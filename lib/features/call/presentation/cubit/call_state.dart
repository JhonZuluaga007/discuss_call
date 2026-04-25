import 'package:equatable/equatable.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../../domain/entities/ice_server.dart';
import '../../domain/entities/rtc_session.dart';

enum CallStatus { idle, connecting, active, ended, error }

class CallState extends Equatable {
  final CallStatus status;
  final int? channelId;
  final int? selfSessionId;
  final bool isMuted;
  final bool isCameraOn;
  final bool isDeaf;
  final List<IceServer> iceServers;
  final Map<int, RtcSession> remoteSessions;
  final Map<int, RTCVideoRenderer> remoteRenderers;
  final RTCVideoRenderer? localRenderer;
  final String? errorMessage;

  const CallState({
    this.status = CallStatus.idle,
    this.channelId,
    this.selfSessionId,
    this.isMuted = false,
    this.isCameraOn = false,
    this.isDeaf = false,
    this.iceServers = const [],
    this.remoteSessions = const {},
    this.remoteRenderers = const {},
    this.localRenderer,
    this.errorMessage,
  });

  CallState copyWith({
    CallStatus? status,
    int? channelId,
    int? selfSessionId,
    bool? isMuted,
    bool? isCameraOn,
    bool? isDeaf,
    List<IceServer>? iceServers,
    Map<int, RtcSession>? remoteSessions,
    Map<int, RTCVideoRenderer>? remoteRenderers,
    RTCVideoRenderer? localRenderer,
    String? errorMessage,
  }) =>
      CallState(
        status: status ?? this.status,
        channelId: channelId ?? this.channelId,
        selfSessionId: selfSessionId ?? this.selfSessionId,
        isMuted: isMuted ?? this.isMuted,
        isCameraOn: isCameraOn ?? this.isCameraOn,
        isDeaf: isDeaf ?? this.isDeaf,
        iceServers: iceServers ?? this.iceServers,
        remoteSessions: remoteSessions ?? this.remoteSessions,
        remoteRenderers: remoteRenderers ?? this.remoteRenderers,
        localRenderer: localRenderer ?? this.localRenderer,
        errorMessage: errorMessage ?? this.errorMessage,
      );

  @override
  List<Object?> get props => [
        status, channelId, selfSessionId, isMuted, isCameraOn, isDeaf,
        iceServers, remoteSessions, remoteRenderers, localRenderer, errorMessage,
      ];
}
