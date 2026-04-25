import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import '../../domain/repositories/call_repository.dart';
import '../cubit/call_cubit.dart';
import '../cubit/call_state.dart';

class CallPage extends StatefulWidget {
  final int channelId;
  final bool withVideo;
  final CallCubit cubit;
  final CallRepository repository;

  const CallPage({
    super.key,
    required this.channelId,
    required this.withVideo,
    required this.cubit,
    required this.repository,
  });

  @override
  State<CallPage> createState() => _CallPageState();
}

class _CallPageState extends State<CallPage> {
  @override
  void initState() {
    super.initState();
    widget.repository.connectBus().then((_) {
      widget.cubit.startCall(widget.channelId, withVideo: widget.withVideo);
    });
  }

  @override
  void dispose() {
    debugPrint('[CallPage] dispose() — status:${widget.cubit.state.status}');
    widget.repository.disconnectBus();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: widget.cubit,
      child: BlocListener<CallCubit, CallState>(
        listener: (context, state) {
          if (state.status == CallStatus.ended) {
            Navigator.of(context).pop();
          }
          if (state.status == CallStatus.error && state.errorMessage != null) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(state.errorMessage!),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 4),
            ));
          }
        },
        child: const _CallBody(),
      ),
    );
  }
}

class _CallBody extends StatelessWidget {
  const _CallBody();

  @override
  Widget build(BuildContext context) {
    // context.watch rebuilds this widget on every state change
    final state = context.watch<CallCubit>().state;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // Remote video full screen
          if (state.remoteRenderers.isNotEmpty)
            RTCVideoView(
              state.remoteRenderers.values.first,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else
            const Center(child: Icon(Icons.person, size: 80, color: Colors.white54)),

          // Local preview PiP
          if (state.isCameraOn && state.localRenderer != null)
            Positioned(
              top: 48, right: 16, width: 100, height: 140,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: RTCVideoView(state.localRenderer!, mirror: true),
              ),
            ),

          // Connecting overlay
          if (state.status == CallStatus.connecting)
            const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Colors.white),
                  SizedBox(height: 16),
                  Text('Connecting...', style: TextStyle(color: Colors.white)),
                ],
              ),
            ),

          // Controls
          const Positioned(bottom: 48, left: 0, right: 0, child: _CallControls()),
        ],
      ),
    );
  }
}

class _CallControls extends StatelessWidget {
  const _CallControls();

  @override
  Widget build(BuildContext context) {
    // Each rebuild reads fresh state from the cubit
    final state = context.watch<CallCubit>().state;
    final cubit = context.read<CallCubit>();

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _ControlButton(
          icon: state.isMuted ? Icons.mic_off : Icons.mic,
          label: state.isMuted ? 'Unmute' : 'Mute',
          onTap: () => cubit.toggleMute(),
          active: state.isMuted,
        ),
        _ControlButton(
          icon: Icons.call_end,
          label: 'End',
          onTap: () => cubit.endCall(),
          color: Colors.red,
        ),
        _ControlButton(
          icon: state.isCameraOn ? Icons.videocam : Icons.videocam_off,
          label: state.isCameraOn ? 'Cam off' : 'Cam on',
          onTap: () => cubit.toggleCamera(),
          active: state.isCameraOn,
        ),
        if (state.isCameraOn)
          _ControlButton(
            icon: Icons.flip_camera_ios,
            label: 'Flip',
            onTap: cubit.switchCamera,
          ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final Color? color;

  const _ControlButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final bg = color ?? (active ? Colors.white24 : Colors.white12);
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: bg,
            child: Icon(icon, color: Colors.white, size: 26),
          ),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
        ],
      ),
    );
  }
}
