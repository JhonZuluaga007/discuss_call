import '../entities/call_results.dart';
import '../entities/signaling.dart';
import '../repositories/call_repository.dart';

class JoinCallUseCase {
  final CallRepository _repo;
  const JoinCallUseCase(this._repo);

  Future<JoinCallResult> call(int channelId, {bool camera = false}) =>
      _repo.joinCall(channelId, camera: camera);
}

class LeaveCallUseCase {
  final CallRepository _repo;
  const LeaveCallUseCase(this._repo);

  Future<void> call(int channelId) => _repo.leaveCall(channelId);
}

class SendPeerNotificationsUseCase {
  final CallRepository _repo;
  const SendPeerNotificationsUseCase(this._repo);

  Future<void> call(List<PeerNotification> notifications) =>
      _repo.sendPeerNotifications(notifications);
}

class UpdateSessionUseCase {
  final CallRepository _repo;
  const UpdateSessionUseCase(this._repo);

  Future<void> call(int sessionId, UpdateSessionValues values) =>
      _repo.updateSession(sessionId, values);
}

class PingUseCase {
  final CallRepository _repo;
  const PingUseCase(this._repo);

  Future<PingResult> call(int channelId, int rtcSessionId, List<int> checkSessionIds) =>
      _repo.ping(channelId, rtcSessionId, checkSessionIds);
}
