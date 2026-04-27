# FixGlass Flutter WebRTC — Contexto del Proyecto

**Última actualización:** 2026-04-24  
**Estado:** Conexión WebRTC establecida. App recibe audio/video del web. Fix aplicado para transmisión de audio/video de la app al web (pendiente de validar).

---

## 1. Stack y configuración

| Item | Valor |
|------|-------|
| Backend | `https://erp-staging.fix.glass` |
| Database | `fixglass-staging-30048499` |
| Canal de prueba | `channel_id: 8747` ("Thomas Hukin, Rhodri Thomas") |
| Usuario de prueba | `rhodri@fix.glass` / `fg@2026` |
| session_id | **84 chars** (no 42 como dice la doc) — solo en `Set-Cookie` header, NO en body |

### Dependencias (pubspec.yaml)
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

## 2. Arquitectura

```
lib/
├── core/
│   ├── config/app_config.dart          # baseUrl, database, testChannelId
│   ├── di/service_locator.dart         # get_it setup
│   └── network/odoo_rpc_client.dart    # JSON-RPC con session cookie
└── features/call/
    ├── domain/entities/                # ice_server, rtc_session, channel_member, partner, signaling
    ├── domain/repositories/call_repository.dart
    ├── domain/usecases/call_usecases.dart
    ├── data/models/call_models.dart    # fromJson con shapes reales
    ├── data/datasources/
    │   ├── call_remote_datasource.dart # HTTP endpoints
    │   ├── call_bus_datasource.dart    # WebSocket + HTTP longpoll fallback
    │   └── webrtc_service.dart         # PeerConnection + media
    ├── data/repositories/call_repository_impl.dart
    └── presentation/
        ├── cubit/call_cubit.dart + call_state.dart
        └── pages/call_page.dart
```

---

## 3. Hallazgos críticos del servidor

### 3.1 WebSocket no entrega eventos en staging
El gevent/bus worker de Odoo staging **no hace push por WebSocket**.  
**Fix:** HTTP longpoll fallback cada 5s a `/websocket/peek_notifications` en `OdooBusDatasource`.

### 3.2 session_id tiene 84 chars, no 42
Solo existe en `Set-Cookie` header, NO en el body del response.
```dart
final sessionId = RegExp(r'session_id=([^;,\s]+)').firstMatch(rawCookie)?.group(1);
```

### 3.3 Shapes reales del response
| Campo | Doc dice | Real |
|-------|----------|------|
| `selfSession` | `{"id": 101}` | `101` (bare int) |
| `discuss.channel.rtc.session` | dict keyed by id | List |
| `channelMember` | objeto anidado | bare int |
| `thread` en member | `channel` | `thread` |
| Flags de estado en join | presentes | NO presentes — llegan por bus/data channel |

### 3.4 Offer del web
El web envía `m=application` only cuando no tiene micrófono activo.  
Cuando activa el mic envía un nuevo offer con `m=audio sendrecv`.

---

## 4. Flujo de señalización

```
1. connectBus() → peek_notifications (HTTP) → WebSocket → subscribe frame
2. startCall() → getUserMedia → join_call → emit active
3. Web hace join_call → bus ADD event → app crea PeerConnection con addTrack()
4. Web envía offer (m=application) → app responde con answer + ICE
5. App envía su propio offer (m=audio+video) inmediatamente después del answer
6. Web responde con answer (m=audio sendrecv + m=video sendrecv)
7. onTrack kind=audio/video → media fluye en ambas direcciones
8. ping cada 30s para mantener sesión viva
```

**REGLA:** La app es siempre el answerer en el primer intercambio. El web siempre inicia.

---

## 5. Bugs encontrados y corregidos

| # | Síntoma | Causa | Fix |
|---|---------|-------|-----|
| 1 | `Called in wrong signalingState: stable` | Rollback en estado stable | Solo rollback en `have-local-offer` |
| 2 | Answer solo con `m=application` | Pre-transceivers desalineaban m-lines | Usar `addTrack()` en lugar de `addTransceiver()+replaceTrack()` |
| 3 | Race condition offer/answer | App enviaba offer al crear peer | NO llamar `createAndSendOffer()` al inicializar |
| 4 | Bus no recibía eventos | session_id leído del body (no existe) | Leer solo del `Set-Cookie` header |
| 5 | `lastBusId` siempre 0 | Gevent worker inactivo en staging | HTTP longpoll fallback cada 5s |
| 6 | `Buffered offer for unknown peer` | Offer llegaba antes de crear el peer | Buffer `_pendingOffers` vaciado al crear el peer |
| 7 | App no transmitía audio/video al web | `addTransceiver()` transceivers quedaban `stopped` | Reemplazado por `addTrack()` — siempre incluye m-lines en offers |

---

## 6. Implementación PeerConnection — decisiones clave

**Archivo:** `lib/features/call/data/datasources/webrtc_service.dart`  
**Referencia:** `/Users/jhonzuluaga/Documents/berako/fixglass-mobile/lib/features/discuss_call/data/rtc/odoo_rtc_peer_session.dart`

```
✅ addTrack(track, stream) — NO addTransceiver()+replaceTrack()
   Razón: addTrack() siempre genera m-lines en offers posteriores.
   addTransceiver() queda stopped si el primer intercambio no lo incluyó.

✅ Data channel negotiated=true, id=1 ANTES de cualquier SDP

✅ onRenegotiationNeeded con guard _initialNegotiationDone
   Razón: evita enviar offer antes del primer intercambio completo.

✅ handleOffer usa await pc.getSignalingState() (async, no síncrono)

✅ ICE candidates se bufferean en _pendingIce si remote description no está seteada

✅ onTrack maneja streams=0 creando stream sintético (Unified Plan)

✅ Después del primer answer → app envía su propio offer con audio/video
   Razón: el web puede no tener mic activo en el primer offer.

✅ Helper.setSpeakerphoneOn(true) en onTrack kind=audio (Android routing)
```

---

## 7. Estado actual

### ✅ Funcionando
- Conexión WebRTC: `Connected + ICE Completed`
- App recibe audio del web (`onTrack kind=audio`)
- App recibe video del web (`onTrack kind=video`, VP8 decodificando)
- App envía offer/answer/ICE al servidor (`sent OK`)
- DataChannel abierto

### ⏳ Pendiente de validar (fix aplicado, no probado aún)
- App transmite audio/video al web
- **Fix:** `addTrack()` en lugar de `addTransceiver()`
- **Evidencia del problema:** offer de la app tenía solo `m=application`
- **Resultado esperado:** `OFFER SDP: m=audio sendrecv | m=video sendrecv | m=video recvonly`

### 📋 Pendiente de implementar
- [ ] Phase 3: FCM incoming call notifications
- [ ] Phase 4: SFU para group calls (3+ participantes)
- [ ] Wakelock durante llamadas
- [ ] Background audio continuation

---

## 8. Configuración Android

**`android/app/build.gradle.kts`:** `minSdk = 21`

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

## 9. Diagnóstico útil

```bash
# Logs filtrados
adb logcat | grep -E "flutter.*\[PC:|flutter.*\[Bus|flutter.*\[Call"

# Ver qué envió la app al servidor (reemplazar LAST_ID)
curl -s -X POST 'https://erp-staging.fix.glass/websocket/peek_notifications' \
  -H 'Content-Type: application/json' \
  -H 'Cookie: session_id=<SESSION>' \
  -d '{"jsonrpc":"2.0","method":"call","id":1,"params":{"channels":[],"last":<LAST_ID>,"is_first_poll":false}}'
```
