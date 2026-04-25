# FixGlass Flutter WebRTC — Contexto del Proyecto

**Última actualización:** 2026-04-24  
**Estado:** Conexión WebRTC establecida (Connected + DataChannel Open). Audio/video pendiente de validación con web client activo.

---

## 1. Stack y configuración

| Item | Valor |
|------|-------|
| Backend | `https://erp-staging.fix.glass` |
| Database | `fixglass-staging-30048499` |
| Canal de prueba | `channel_id: 8747` ("Thomas Hukin, Rhodri Thomas") |
| Usuario de prueba | `rhodri@fix.glass` / `fg@2026` |
| session_id | 84 chars (no 42 como dice la doc) — solo en `Set-Cookie` header, NO en body |

### Dependencias clave (pubspec.yaml)
```yaml
flutter_webrtc: ^1.4.1
web_socket_channel: ^3.0.0
flutter_bloc: ^9.1.1
get_it: ^9.2.1
http: ^1.2.0
equatable: ^2.0.5
uuid: ^4.0.0
logger: ^2.0.0
permission_handler: ^11.0.0
```

---

## 2. Arquitectura implementada

```
lib/
├── core/
│   ├── config/app_config.dart          # baseUrl, database, testChannelId, wsUrl
│   ├── di/service_locator.dart         # get_it setup
│   └── network/odoo_rpc_client.dart    # JSON-RPC con session cookie
│
└── features/call/
    ├── domain/
    │   ├── entities/                   # ice_server, rtc_session, channel_member,
    │   │                               # partner, call_results, signaling
    │   ├── repositories/call_repository.dart
    │   └── usecases/call_usecases.dart
    │
    ├── data/
    │   ├── models/call_models.dart     # fromJson con shapes reales del servidor
    │   ├── datasources/
    │   │   ├── call_remote_datasource.dart   # HTTP endpoints
    │   │   ├── call_bus_datasource.dart      # WebSocket + HTTP longpoll fallback
    │   │   └── webrtc_service.dart           # PeerConnection + media
    │   └── repositories/call_repository_impl.dart
    │
    └── presentation/
        ├── cubit/call_cubit.dart + call_state.dart
        └── pages/call_page.dart
```

---

## 3. Hallazgos críticos del servidor (NO cambiar)

### 3.1 WebSocket no entrega eventos en staging
El worker de gevent/bus de Odoo staging **no envía eventos por WebSocket push**.  
**Solución:** HTTP longpoll fallback cada 5s a `/websocket/peek_notifications`.  
El web client de Odoo hace lo mismo automáticamente.

### 3.2 session_id tiene 84 chars, no 42
La documentación dice 42 chars. El servidor real devuelve 84.  
**Extracción correcta:** Solo del header `Set-Cookie`, NO del body del response.
```dart
final sessionId = RegExp(r'session_id=([^;,\s]+)').firstMatch(rawCookie)?.group(1);
```

### 3.3 Shapes reales del response (corregidos vs documentación)
| Campo | Doc dice | Real |
|-------|----------|------|
| `selfSession` | `{"id": 101}` | `101` (bare int) |
| `discuss.channel.rtc.session` | dict keyed by id | List |
| `channelMember` en session | objeto anidado | bare int |
| `thread` en member | `channel` | `thread` |
| `persona` en member | objeto con name | `{id, type}` |
| Flags de estado en join | presentes | NO presentes |

### 3.4 Offer del web solo tiene m=application cuando no tiene micrófono activo
El web envía `m=application` only cuando no tiene audio activo.  
Cuando activa el micrófono envía un nuevo offer con `m=audio`.

---

## 4. Flujo de señalización correcto

```
1. connectBus() → peek_notifications (HTTP) → WebSocket connect → subscribe frame
2. startCall() → getUserMedia → join_call → emit active
3. Web hace join_call → bus ADD event → app crea PeerConnection
4. Web envía offer → app responde con answer + ICE candidates
5. onRenegotiationNeeded (post-answer) → app envía offer con audio/video
6. Web responde con answer → audio/video fluye
7. ping cada 30s para mantener sesión viva
```

**IMPORTANTE:** La app es SIEMPRE el answerer en el primer intercambio.  
El web SIEMPRE inicia el offer. NO llamar `createAndSendOffer()` al crear el peer.

---

## 5. Bugs encontrados y corregidos

### Bug 1 — Anti-glare incorrecto (CORREGIDO)
**Síntoma:** `WEBRTC_SET_LOCAL_DESCRIPTION_ERROR: Called in wrong signalingState: stable`  
**Causa:** Rollback se llamaba en estado `stable`. Solo es válido en `have-local-offer`.  
**Fix:** `if (state != RTCSignalingState.RTCSignalingStateStable)` antes del rollback.

### Bug 2 — Pre-transceivers causaban m-line mismatch (CORREGIDO)
**Síntoma:** `Transceivers after setRemoteDescription: 0`, answer solo con `m=application`  
**Causa:** Pre-añadir `[audio, video, video]` antes del offer del web desalineaba los m-lines.  
El web incluye `m=application` como mid:0 en su SDP.  
**Fix:** Pre-añadir transceivers SÍ es correcto (doc §6), pero los tracks se adjuntan  
por índice ANTES de que llegue el offer, no después.

### Bug 3 — Race condition offer/answer (CORREGIDO)
**Síntoma:** App enviaba offer propio → web respondía con answer → app lo ignoraba  
**Causa:** App llamaba `createAndSendOffer()` al crear el peer, causando colisión con el offer del web.  
**Fix:** NO llamar `createAndSendOffer()` al inicializar. Solo `onRenegotiationNeeded` lo dispara,  
y solo después de `_initialNegotiationDone = true`.

### Bug 4 — session_id no extraído correctamente en Android (CORREGIDO)
**Síntoma:** Bus conectaba pero no recibía eventos  
**Causa:** Intentaba leer `session_id` del body del response (no existe en Odoo)  
**Fix:** Leer solo del `Set-Cookie` header con regex sin restricción de longitud.

### Bug 5 — Bus WebSocket no entregaba eventos (CORREGIDO)
**Síntoma:** `lastBusId` siempre 0, cero frames recibidos  
**Causa:** Gevent worker no activo en staging  
**Fix:** HTTP longpoll fallback cada 5s en `OdooBusDatasource`.

### Bug 6 — Peer creado después de que llegaba el offer (CORREGIDO)
**Síntoma:** `Buffered offer for unknown peer X`  
**Causa:** `mailRecordInsert` ADD y `peerNotification` llegaban en el mismo poll batch  
**Fix:** Buffer de offers pendientes en `_pendingOffers`, se vacía al crear el peer.

---

## 6. Implementación de PeerConnection (estado final)

Basada en `/Users/jhonzuluaga/Documents/berako/fixglass-mobile/lib/features/discuss_call/data/rtc/odoo_rtc_peer_session.dart`

**Puntos clave:**
- Pre-añade 3 transceivers: `[audio SendRecv, video SendRecv, video RecvOnly]`
- Data channel `negotiated=true, id=1` ANTES de cualquier SDP
- `_attachLocalTracks()` por índice: `[0]=audio, [1]=video`
- `onRenegotiationNeeded` con guard `_initialNegotiationDone`
- `handleOffer` usa `await pc.getSignalingState()` (async)
- ICE candidates se bufferean si remote description no está seteada
- `onTrack` maneja `streams=0` creando stream sintético

---

## 7. Configuración Android requerida

**`android/app/build.gradle.kts`:**
```kotlin
minSdk = 21  // requerido por permission_handler y flutter_webrtc
```

**`AndroidManifest.xml`:**
```xml
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.RECORD_AUDIO" />
<uses-permission android:name="android.permission.CAMERA" />
<uses-permission android:name="android.permission.MODIFY_AUDIO_SETTINGS" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
```

---

## 8. Próximos pasos (pendientes)

- [ ] Validar que audio llega cuando web activa micrófono (onTrack kind:audio)
- [ ] Validar que video llega cuando web activa cámara
- [ ] Verificar Answer SDP tiene `m=audio a=sendrecv` (no `a=inactive`)
- [ ] Implementar `Helper.setSpeakerphoneOn(true)` para audio por altavoz
- [ ] Phase 3: FCM incoming call notifications
- [ ] Phase 4: SFU para group calls (3+ participantes)

---

## 9. Comandos útiles de diagnóstico

```bash
# Ver logs de la app en tiempo real
adb logcat -s flutter:V | grep -E "Bus|Call|PC:|WebRTC"

# Verificar sesión activa en Odoo
curl -s -X POST 'https://erp-staging.fix.glass/websocket/peek_notifications' \
  -H 'Content-Type: application/json' \
  -H 'Cookie: session_id=<SESSION>' \
  -d '{"jsonrpc":"2.0","method":"call","id":1,"params":{"channels":[],"last":0,"is_first_poll":true}}'
```

---

## 10. Proyecto de referencia

`/Users/jhonzuluaga/Documents/berako/fixglass-mobile/` — implementación Flutter que ya funciona.  
Archivos clave:
- `lib/features/discuss_call/data/rtc/odoo_rtc_peer_session.dart` — PeerConnection
- `lib/services/chat/odoo_bus_websocket_service.dart` — WebSocket + HTTP fallback
- `lib/features/discuss_call/data/datasources/discuss_call_remote_datasource.dart` — HTTP endpoints
