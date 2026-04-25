import 'package:flutter_application_1/core/config/app_config.dart';
import 'package:flutter_application_1/core/network/odoo_rpc_client.dart';
import 'package:flutter_application_1/features/call/data/datasources/call_bus_datasource.dart';
import 'package:flutter_application_1/features/call/data/datasources/call_remote_datasource.dart';
import 'package:flutter_application_1/features/call/data/datasources/webrtc_service.dart';
import 'package:flutter_application_1/features/call/data/repositories/call_repository_impl.dart';
import 'package:flutter_application_1/features/call/domain/repositories/call_repository.dart';
import 'package:flutter_application_1/features/call/domain/usecases/call_usecases.dart';
import 'package:flutter_application_1/features/call/presentation/cubit/call_cubit.dart';
import 'package:get_it/get_it.dart';

final sl = GetIt.instance;

/// Call this once after authentication with the session cookie from login.
/// [sessionCookie] format: 'session_id=<42-char-value>'
void setupCallDependencies({required String sessionCookie}) {
  // Core
  sl.registerLazySingleton<OdooRpcClient>(
    () => OdooRpcClient(baseUrl: AppConfig.baseUrl, sessionCookie: sessionCookie),
  );

  // Data sources
  sl.registerLazySingleton<CallRemoteDatasource>(
    () => CallRemoteDatasource(sl<OdooRpcClient>()),
  );
  sl.registerLazySingleton<OdooBusDatasource>(
    () => OdooBusDatasource(
      baseUrl: AppConfig.baseUrl,
      sessionCookie: sessionCookie,
    ),
  );

  // Repository
  sl.registerLazySingleton<CallRepository>(
    () => CallRepositoryImpl(
      remote: sl<CallRemoteDatasource>(),
      bus: sl<OdooBusDatasource>(),
    ),
  );

  // Use cases
  sl.registerLazySingleton(() => JoinCallUseCase(sl<CallRepository>()));
  sl.registerLazySingleton(() => LeaveCallUseCase(sl<CallRepository>()));
  sl.registerLazySingleton(() => SendPeerNotificationsUseCase(sl<CallRepository>()));
  sl.registerLazySingleton(() => UpdateSessionUseCase(sl<CallRepository>()));
  sl.registerLazySingleton(() => PingUseCase(sl<CallRepository>()));

  // WebRtcService y CallCubit — factory para que cada llamada tenga instancias frescas.
  // Se crean juntos para resolver la dependencia circular via callbacks.
  sl.registerFactory<CallCubit>(() {
    late CallCubit cubit;
    final webRtc = WebRtcService(
      sendNotifications: sl<SendPeerNotificationsUseCase>(),
      onRemoteVideoReady: (id, renderer) => cubit.onRemoteVideoReady(id, renderer),
      onRemoteInfo: (id, info) => cubit.onRemoteInfo(id, info),
      onPeerDisconnected: (id) => cubit.onPeerDisconnected(id),
    );
    cubit = CallCubit(
      joinCall: sl<JoinCallUseCase>(),
      leaveCall: sl<LeaveCallUseCase>(),
      sendNotifications: sl<SendPeerNotificationsUseCase>(),
      updateSession: sl<UpdateSessionUseCase>(),
      ping: sl<PingUseCase>(),
      webRtc: webRtc,
      busEvents: sl<CallRepository>().busEvents,
    );
    return cubit;
  });
}

/// Reset call-specific registrations (call after logout or session expiry).
Future<void> resetCallDependencies() async {
  await sl.resetLazySingleton<OdooRpcClient>();
  await sl.resetLazySingleton<CallRemoteDatasource>();
  await sl.resetLazySingleton<OdooBusDatasource>();
  await sl.resetLazySingleton<CallRepository>();
}
