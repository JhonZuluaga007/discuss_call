import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:logger/logger.dart';
import '../../data/datasources/webrtc_service.dart';
import '../../data/models/call_models.dart';
import '../../domain/entities/rtc_session.dart';
import '../../domain/entities/signaling.dart';
import '../../domain/usecases/call_usecases.dart';
import 'call_state.dart';

class CallCubit extends Cubit<CallState> {
  final JoinCallUseCase _joinCall;
  final LeaveCallUseCase _leaveCall;
  // ignore: unused_field — passed to WebRtcService at construction time via DI
  final SendPeerNotificationsUseCase _sendNotifications;
  final UpdateSessionUseCase _updateSession;
  final PingUseCase _ping;
  final WebRtcService _webRtc;
  final _log = Logger(printer: PrettyPrinter(methodCount: 0));

  StreamSubscription? _busSub;
  Timer? _pingTimer;

  CallCubit({
    required JoinCallUseCase joinCall,
    required LeaveCallUseCase leaveCall,
    required SendPeerNotificationsUseCase sendNotifications,
    required UpdateSessionUseCase updateSession,
    required PingUseCase ping,
    required WebRtcService webRtc,
    required Stream<BusEvent> busEvents,
  })  : _joinCall = joinCall,
        _leaveCall = leaveCall,
        _sendNotifications = sendNotifications,
        _updateSession = updateSession,
        _ping = ping,
        _webRtc = webRtc,
        super(const CallState()) {
    _busSub = busEvents.listen(_onBusEvent);
  }

  Future<void> startCall(int channelId, {bool withVideo = false}) async {
    _log.i('[Call] startCall — channelId:$channelId video:$withVideo');
    emit(state.copyWith(status: CallStatus.connecting, channelId: channelId));

    try {
      _log.d('[Call] Requesting local media...');
      final localStream = await _webRtc.initLocalStream(video: withVideo);
      _log.i('[Call] Local media OK — audio:${localStream.getAudioTracks().length} video:${localStream.getVideoTracks().length}');

      _log.d('[Call] Initializing local renderer...');
      final localRenderer = RTCVideoRenderer();
      await localRenderer.initialize();
      localRenderer.srcObject = localStream;
      _log.d('[Call] Local renderer OK');

      _log.d('[Call] Calling join_call on channel $channelId...');
      final result = await _joinCall(channelId, camera: withVideo);
      _log.i('[Call] join_call OK — selfSession:${result.selfSessionId} sessions:${result.sessions.length} iceServers:${result.iceServers.length}');

      // Emit active BEFORE creating peer connections (avoids blocking main thread before state update)
      emit(state.copyWith(
        status: CallStatus.active,
        selfSessionId: result.selfSessionId,
        isCameraOn: withVideo,
        iceServers: result.iceServers,
        localRenderer: localRenderer,
      ));

      for (final session in result.sessions) {
        if (session.id == result.selfSessionId) continue;
        _log.d('[Call] Adding remote peer session:${session.id}');
        await _addRemoteSession(session, result);
      }

      _startPingTimer(channelId, result.selfSessionId);
      _log.i('[Call] Call active — waiting for bus events...');
    } catch (e, st) {
      _log.e('[Call] startCall FAILED at: $e', error: e, stackTrace: st);
      if (!isClosed) emit(state.copyWith(status: CallStatus.error, errorMessage: e.toString()));
    }
  }

  Future<void> _addRemoteSession(RtcSession session, dynamic joinResult) async {
    final sessions = Map<int, RtcSession>.from(state.remoteSessions);
    sessions[session.id] = session;
    emit(state.copyWith(remoteSessions: sessions));

    await _webRtc.addPeer(
      remoteSessionId: session.id,
      selfSessionId: state.selfSessionId!,
      channelId: state.channelId!,
      iceServers: joinResult.iceServers,
    );
  }

  void _onBusEvent(BusEvent event) {
    _log.d('[Call] Bus event → type:${event.type.name} id:${event.notificationId}');
    switch (event.type) {
      case BusEventType.peerNotification:
        _handlePeerNotification(event.payload);
      case BusEventType.updateAndBroadcast:
        _handleSessionUpdate(event.payload);
      case BusEventType.sessionEnded:
        _handleSessionEnded(event.payload);
      case BusEventType.rtcSessionsUpdate:
        _handleRtcSessionsUpdate(event.payload);
      // mail.record/insert carries rtcSessions ADD when a peer joins after us
      case BusEventType.mailRecordInsert:
        _handleRtcSessionsUpdate(event.payload);
      default:
        break;
    }
  }

  void _handlePeerNotification(Map<String, dynamic> payload) {
    final senderSessionId = payload['sender'] as int;
    final notifications = BusEventModel.parsePeerNotifications(payload);

    for (final content in notifications) {
      final sigEvent = content['event'] as String;
      final sigPayload = content['payload'] as Map<String, dynamic>? ?? {};
      _webRtc.handleSignalingEvent(senderSessionId, sigEvent, sigPayload);
    }
  }

  void _handleSessionUpdate(Map<String, dynamic> payload) {
    // payload contains session records with camelCase state flags
    final sessionList = payload['discuss.channel.rtc.session'] as List<dynamic>? ?? [];
    final sessions = Map<int, RtcSession>.from(state.remoteSessions);

    for (final s in sessionList) {
      final data = s as Map<String, dynamic>;
      final id = data['id'] as int;
      if (sessions.containsKey(id)) {
        sessions[id] = RtcSessionModel.applyStateUpdate(sessions[id]!, data);
      }
    }
    emit(state.copyWith(remoteSessions: sessions));
  }

  void _handleSessionEnded(Map<String, dynamic> payload) {
    final sessionId = payload['sessionId'] as int?;
    if (sessionId == null) return;
    _removePeer(sessionId);
  }

  void _handleRtcSessionsUpdate(Map<String, dynamic> payload) {
    final channelList = payload['discuss.channel'] as List<dynamic>? ?? [];
    for (final ch in channelList) {
      final chMap = ch as Map<String, dynamic>;
      if (chMap['id'] != state.channelId) continue;
      final commands = chMap['rtcSessions'] as List<dynamic>? ?? [];
      for (final cmd in commands) {
        final op = (cmd as List<dynamic>)[0] as String;
        final ids = (cmd[1] as List<dynamic>).cast<int>();
        if (op == 'ADD') {
          for (final sessionId in ids) {
            if (sessionId == state.selfSessionId) continue;
            if (state.remoteSessions.containsKey(sessionId)) continue;
            _log.i('[Call] New peer joined via bus ADD — session:$sessionId');
            final sessions = Map<int, RtcSession>.from(state.remoteSessions);
            sessions[sessionId] = RtcSession(id: sessionId, channelMemberId: 0);
            emit(state.copyWith(remoteSessions: sessions));
            // addPeer is async — signaling events that arrive before it finishes
            // are buffered in WebRtcService and replayed once the peer is ready
            _webRtc.addPeer(
              remoteSessionId: sessionId,
              selfSessionId: state.selfSessionId!,
              channelId: state.channelId!,
              iceServers: state.iceServers,
            );
          }
        }
        if (op == 'DELETE') {
          for (final sessionId in ids) {
            _removePeer(sessionId);
          }
        }
      }
    }
  }

  Future<void> toggleMute() async {
    final muted = !state.isMuted;
    _webRtc.toggleMute(muted);
    emit(state.copyWith(isMuted: muted));
    if (state.selfSessionId != null) {
      await _updateSession(state.selfSessionId!, UpdateSessionValues(isMuted: muted));
    }
  }

  Future<void> toggleCamera() async {
    final on = !state.isCameraOn;
    _webRtc.toggleCamera(on);
    emit(state.copyWith(isCameraOn: on));
    if (state.selfSessionId != null) {
      await _updateSession(state.selfSessionId!, UpdateSessionValues(isCameraOn: on));
    }
  }

  void switchCamera() => _webRtc.switchCamera();

  Future<void> endCall() async {
    _stopPingTimer();
    if (state.channelId != null) {
      await _leaveCall(state.channelId!);
    }
    await _webRtc.dispose();
    emit(const CallState(status: CallStatus.ended));
  }

  void _removePeer(int sessionId) {
    _webRtc.removePeer(sessionId);
    final sessions = Map<int, RtcSession>.from(state.remoteSessions)..remove(sessionId);
    final renderers = Map<int, RTCVideoRenderer>.from(state.remoteRenderers)..remove(sessionId);
    emit(state.copyWith(remoteSessions: sessions, remoteRenderers: renderers));
  }

  void _startPingTimer(int channelId, int selfSessionId) {
    _pingTimer = Timer.periodic(const Duration(seconds: 30), (_) async {
      try {
        final result = await _ping(
          channelId,
          selfSessionId,
          state.remoteSessions.keys.toList(),
        );
        // Remove stale peers reported by server
        for (final id in result.removedSessions) {
          _removePeer(id);
        }
      } catch (_) {}
    });
  }

  void _stopPingTimer() {
    _pingTimer?.cancel();
    _pingTimer = null;
  }

  // Called by WebRtcService callbacks
  void onRemoteVideoReady(int sessionId, RTCVideoRenderer renderer) {
    final renderers = Map<int, RTCVideoRenderer>.from(state.remoteRenderers);
    renderers[sessionId] = renderer;
    emit(state.copyWith(remoteRenderers: renderers));
  }

  void onRemoteInfo(int sessionId, Map<String, dynamic> info) {
    final sessions = Map<int, RtcSession>.from(state.remoteSessions);
    if (sessions.containsKey(sessionId)) {
      sessions[sessionId] = RtcSessionModel.applyInfoEvent(sessions[sessionId]!, info);
      emit(state.copyWith(remoteSessions: sessions));
    }
  }

  void onPeerDisconnected(int sessionId) => _removePeer(sessionId);

  @override
  Future<void> close() {
    _busSub?.cancel();
    _stopPingTimer();
    return super.close();
  }
}
