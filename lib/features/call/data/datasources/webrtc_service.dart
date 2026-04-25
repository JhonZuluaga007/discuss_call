import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../domain/entities/ice_server.dart';
import '../../domain/entities/signaling.dart';
import '../../domain/usecases/call_usecases.dart';

class PeerConnection {
  PeerConnection({
    required this.remoteSessionId,
    required this.selfSessionId,
    required this.channelId,
    required List<IceServer> iceServers,
    required SendPeerNotificationsUseCase sendNotifications,
    required this.onRemoteStream,
    required this.onConnectionFailed,
    required this.onDataChannelMessage,
  })  : _iceServers = iceServers,
        _sendNotifications = sendNotifications;

  final int remoteSessionId;
  final int selfSessionId;
  final int channelId;
  final List<IceServer> _iceServers;
  final SendPeerNotificationsUseCase _sendNotifications;
  final void Function(MediaStream? stream) onRemoteStream;
  final void Function() onConnectionFailed;
  final void Function(Map<String, dynamic>) onDataChannelMessage;

  RTCPeerConnection? _pc;
  RTCDataChannel? _dataChannel;
  MediaStream? _localStream;
  int _sequence = 0;
  bool _closed = false;
  bool _initialNegotiationDone = false;
  final List<RTCIceCandidate> _pendingIce = [];

  bool get hasPriority => remoteSessionId > selfSessionId;

  Future<void> prepare(MediaStream? localStream) async {
    if (_closed || _pc != null) return;
    _localStream = localStream;

    _pc = await createPeerConnection({'iceServers': _iceServers.map((s) => s.toMap()).toList()});

    // §1.5 Step 9: Pre-add 3 transceivers [audio, camera, screen] — EXACT order
    await _pc!.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendRecv),
    );
    await _pc!.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.SendRecv),
    );
    await _pc!.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );

    // §1.5 Step 8: Negotiated data channel BEFORE any SDP
    _dataChannel = await _pc!.createDataChannel(
      'notifications',
      RTCDataChannelInit()..negotiated = true..id = 1,
    );
    _dataChannel!.onMessage = (msg) {
      try { onDataChannelMessage(jsonDecode(msg.text) as Map<String, dynamic>); } catch (_) {}
    };

    _pc!.onIceCandidate = (c) {
      if (_closed || c.candidate == null || c.candidate!.isEmpty) return;
      _sendIceCandidate(c);
    };

    _pc!.onTrack = (event) {
      debugPrint('[PC:$remoteSessionId] onTrack kind=${event.track.kind} streams=${event.streams.length}');
      if (event.streams.isNotEmpty) {
        onRemoteStream(event.streams.first);
      } else {
        // Unified Plan: track without stream — wrap in synthetic stream
        () async {
          try {
            final s = await createLocalMediaStream('synthetic_$remoteSessionId');
            s.addTrack(event.track);
            onRemoteStream(s);
          } catch (_) {
            onRemoteStream(null);
          }
        }();
      }
    };

    _pc!.onConnectionState = (state) {
      debugPrint('[PC:$remoteSessionId] connectionState=$state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        onConnectionFailed();
      }
    };
    _pc!.onIceConnectionState = (s) => debugPrint('[PC:$remoteSessionId] iceConnectionState=$s');
    _pc!.onSignalingState = (s) => debugPrint('[PC:$remoteSessionId] signalingState=$s');

    _pc!.onRenegotiationNeeded = () {
      if (!_initialNegotiationDone) return; // Don't offer before first exchange
      debugPrint('[PC:$remoteSessionId] onRenegotiationNeeded');
      _createAndSendOffer();
    };

    // §1.5 Step 10: attach local tracks by index
    await _attachLocalTracks();
  }

  Future<void> _attachLocalTracks() async {
    if (_pc == null || _localStream == null) return;
    final transceivers = await _pc!.getTransceivers();
    final audio = _localStream!.getAudioTracks();
    final video = _localStream!.getVideoTracks();
    if (audio.isNotEmpty && transceivers.isNotEmpty) {
      await transceivers[0].sender.replaceTrack(audio.first);
      debugPrint('[PC:$remoteSessionId] audio → transceiver[0]');
    }
    if (video.isNotEmpty && transceivers.length > 1) {
      await transceivers[1].sender.replaceTrack(video.first);
      debugPrint('[PC:$remoteSessionId] video → transceiver[1]');
    }
  }

  Future<void> handleOffer(Map<String, dynamic> payload) async {
    if (_closed) return;
    if (_pc == null) await prepare(_localStream);
    final pc = _pc;
    if (pc == null) return;

    final state = await pc.getSignalingState();
    debugPrint('[PC:$remoteSessionId] handleOffer state=$state');

    if (state != RTCSignalingState.RTCSignalingStateStable) {
      if (hasPriority) {
        // Remote has higher ID = priority. Roll back our offer and accept theirs.
        try { await pc.setLocalDescription(RTCSessionDescription('', 'rollback')); }
        catch (e) { debugPrint('[PC:$remoteSessionId] rollback failed: $e'); }
      } else {
        debugPrint('[PC:$remoteSessionId] ignoring offer (we have priority)');
        return;
      }
    }

    final sdpObj = payload['sdp'];
    if (sdpObj is! Map) return;
    final sdp = sdpObj['sdp']?.toString();
    final type = sdpObj['type']?.toString();
    if (sdp == null || type == null) return;

    await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
    await _drainPendingIce();

    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    _initialNegotiationDone = true;

    // Log answer SDP for Hypothesis B check
    final local = await pc.getLocalDescription();
    if (local?.sdp != null) {
      final lines = local!.sdp!.split('\n')
          .where((l) => l.startsWith('m=') || l.startsWith('a=sendrecv') ||
              l.startsWith('a=recvonly') || l.startsWith('a=sendonly') ||
              l.startsWith('a=inactive'))
          .join(' | ');
      debugPrint('[PC:$remoteSessionId] ANSWER SDP: $lines');
    }

    await _notify({'event': 'answer', 'channelId': channelId,
        'payload': {'sdp': {'type': answer.type, 'sdp': answer.sdp}}});
  }

  Future<void> handleAnswer(Map<String, dynamic> payload) async {
    if (_closed || _pc == null) return;
    final state = await _pc!.getSignalingState();
    if (state != RTCSignalingState.RTCSignalingStateHaveLocalOffer &&
        state != RTCSignalingState.RTCSignalingStateHaveLocalPrAnswer) {
      debugPrint('[PC:$remoteSessionId] ignoring answer in state $state');
      return;
    }
    final sdpObj = payload['sdp'];
    if (sdpObj is! Map) return;
    final sdp = sdpObj['sdp']?.toString();
    final type = sdpObj['type']?.toString();
    if (sdp == null || type == null) return;
    await _pc!.setRemoteDescription(RTCSessionDescription(sdp, type));
    await _drainPendingIce();
    _initialNegotiationDone = true;
  }

  Future<void> handleIceCandidate(Map<String, dynamic> payload) async {
    if (_closed) return;
    final c = payload['candidate'];
    if (c is! Map) return;
    final candidate = RTCIceCandidate(
      c['candidate']?.toString() ?? '',
      c['sdpMid']?.toString(),
      c['sdpMLineIndex'] is int ? c['sdpMLineIndex'] as int
          : int.tryParse(c['sdpMLineIndex']?.toString() ?? ''),
    );
    if (_pc == null) { _pendingIce.add(candidate); return; }
    final desc = await _pc!.getRemoteDescription();
    if (desc == null || (desc.sdp?.isEmpty ?? true)) {
      _pendingIce.add(candidate);
      return;
    }
    try { await _pc!.addCandidate(candidate); }
    catch (e) { debugPrint('[PC:$remoteSessionId] addCandidate: $e'); }
  }

  Future<void> _drainPendingIce() async {
    if (_pc == null || _pendingIce.isEmpty) return;
    final pending = List<RTCIceCandidate>.from(_pendingIce);
    _pendingIce.clear();
    debugPrint('[PC:$remoteSessionId] draining ${pending.length} ICE');
    for (final c in pending) {
      try { await _pc!.addCandidate(c); } catch (_) {}
    }
  }

  Future<void> _createAndSendOffer() async {
    if (_closed || _pc == null) return;
    try {
      _sequence++;
      final offer = await _pc!.createOffer();
      await _pc!.setLocalDescription(offer);
      await _notify({'event': 'offer', 'channelId': channelId,
          'payload': {'sdp': {'type': offer.type, 'sdp': offer.sdp}, 'sequence': _sequence}});
    } catch (e) {
      debugPrint('[PC:$remoteSessionId] createOffer failed: $e');
    }
  }

  Future<void> _sendIceCandidate(RTCIceCandidate c) => _notify({
    'event': 'ice-candidate', 'channelId': channelId,
    'payload': {'candidate': {'candidate': c.candidate, 'sdpMLineIndex': c.sdpMLineIndex, 'sdpMid': c.sdpMid}},
  });

  Future<void> sendDisconnect() async {
    if (_closed) return;
    await _notify({'event': 'disconnect', 'channelId': channelId, 'payload': <String, dynamic>{}});
  }

  Future<void> _notify(Map<String, dynamic> content) async {
    await _sendNotifications([PeerNotification(
      senderSessionId: selfSessionId,
      targetSessionIds: [remoteSessionId],
      event: content['event'] as String,
      channelId: channelId,
      payload: content['payload'] as Map<String, dynamic>,
    )]);
  }

  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    try { await _dataChannel?.close(); } catch (_) {}
    try { await _pc?.close(); } catch (_) {}
    _pc = null;
    _dataChannel = null;
    _pendingIce.clear();
  }
}

class WebRtcService {
  final SendPeerNotificationsUseCase _sendNotifications;
  MediaStream? _localStream;
  final Map<int, PeerConnection> _peers = {};
  final Map<int, List<Map<String, dynamic>>> _pendingOffers = {};

  final void Function(int sessionId, RTCVideoRenderer renderer) onRemoteVideoReady;
  final void Function(int sessionId, Map<String, dynamic> info) onRemoteInfo;
  final void Function(int sessionId) onPeerDisconnected;

  WebRtcService({
    required SendPeerNotificationsUseCase sendNotifications,
    required this.onRemoteVideoReady,
    required this.onRemoteInfo,
    required this.onPeerDisconnected,
  }) : _sendNotifications = sendNotifications;

  Future<MediaStream> initLocalStream({bool video = false}) async {
    final perms = [Permission.microphone];
    if (video) perms.add(Permission.camera);
    final results = await perms.request();
    if (results[Permission.microphone] != PermissionStatus.granted) {
      throw Exception('Microphone permission denied');
    }
    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
      'video': video ? {'facingMode': 'user', 'width': {'ideal': 1280}, 'height': {'ideal': 720}} : false,
    });
    return _localStream!;
  }

  Future<void> addPeer({
    required int remoteSessionId,
    required int selfSessionId,
    required int channelId,
    required List<IceServer> iceServers,
  }) async {
    if (_peers.containsKey(remoteSessionId)) return;

    final renderer = RTCVideoRenderer();
    await renderer.initialize();

    final peer = PeerConnection(
      remoteSessionId: remoteSessionId,
      selfSessionId: selfSessionId,
      channelId: channelId,
      iceServers: iceServers,
      sendNotifications: _sendNotifications,
      onRemoteStream: (stream) {
        if (stream != null) {
          renderer.srcObject = stream;
          onRemoteVideoReady(remoteSessionId, renderer);
        }
      },
      onConnectionFailed: () => onPeerDisconnected(remoteSessionId),
      onDataChannelMessage: (data) {
        final event = data['event'] as String?;
        if (event == 'info') onRemoteInfo(remoteSessionId, data['payload'] as Map<String, dynamic>? ?? {});
        if (event == 'disconnect') onPeerDisconnected(remoteSessionId);
      },
    );

    await peer.prepare(_localStream);
    _peers[remoteSessionId] = peer;

    // Flush any offers that arrived before the peer was ready
    final pending = _pendingOffers.remove(remoteSessionId) ?? [];
    for (final payload in pending) {
      await peer.handleOffer(payload);
    }
  }

  Future<void> handleSignalingEvent(int senderSessionId, String event, Map<String, dynamic> payload) async {
    final peer = _peers[senderSessionId];
    if (peer == null) {
      if (event == 'offer') {
        _pendingOffers.putIfAbsent(senderSessionId, () => []).add(payload);
        debugPrint('[WebRTC] buffered offer for $senderSessionId');
      }
      return;
    }
    switch (event) {
      case 'offer': await peer.handleOffer(payload);
      case 'answer': await peer.handleAnswer(payload);
      case 'ice-candidate': await peer.handleIceCandidate(payload);
      case 'disconnect': onPeerDisconnected(senderSessionId);
    }
  }

  void toggleMute(bool muted) => _localStream?.getAudioTracks().forEach((t) => t.enabled = !muted);
  void toggleCamera(bool on) => _localStream?.getVideoTracks().forEach((t) => t.enabled = on);
  void switchCamera() => _localStream?.getVideoTracks().forEach((t) => Helper.switchCamera(t));

  Future<void> removePeer(int id) async {
    final peer = _peers.remove(id);
    await peer?.sendDisconnect();
    await peer?.dispose();
  }

  Future<void> dispose() async {
    for (final peer in _peers.values) {
      await peer.sendDisconnect();
      await peer.dispose();
    }
    _peers.clear();
    _localStream?.getTracks().forEach((t) => t.stop());
    await _localStream?.dispose();
    _localStream = null;
  }
}
