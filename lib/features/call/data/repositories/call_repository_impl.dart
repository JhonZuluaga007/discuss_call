import '../../domain/entities/call_results.dart';
import '../../domain/entities/signaling.dart';
import '../../domain/repositories/call_repository.dart';
import '../datasources/call_bus_datasource.dart';
import '../datasources/call_remote_datasource.dart';

class CallRepositoryImpl implements CallRepository {
  final CallRemoteDatasource _remote;
  final OdooBusDatasource _bus;

  const CallRepositoryImpl({
    required CallRemoteDatasource remote,
    required OdooBusDatasource bus,
  })  : _remote = remote,
        _bus = bus;

  @override
  Future<JoinCallResult> joinCall(int channelId, {bool camera = false}) =>
      _remote.joinCall(channelId, camera: camera);

  @override
  Future<void> leaveCall(int channelId) => _remote.leaveCall(channelId);

  @override
  Future<void> sendPeerNotifications(List<PeerNotification> notifications) =>
      _remote.sendPeerNotifications(notifications);

  @override
  Future<void> updateSession(int sessionId, UpdateSessionValues values) =>
      _remote.updateSession(sessionId, values);

  @override
  Future<PingResult> ping(int channelId, int rtcSessionId, List<int> checkSessionIds) =>
      _remote.ping(channelId, rtcSessionId, checkSessionIds);

  @override
  Stream<BusEvent> get busEvents => _bus.events;

  @override
  Future<void> connectBus() => _bus.connect();

  @override
  void disconnectBus() => _bus.disconnect();
}
