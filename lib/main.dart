import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'core/config/app_config.dart';
import 'core/di/service_locator.dart';
import 'features/call/domain/repositories/call_repository.dart';
import 'features/call/presentation/cubit/call_cubit.dart';
import 'features/call/presentation/pages/call_page.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FixGlass Call',
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue)),
      home: const LoginPage(),
    );
  }
}

/// Example login page — authenticates against Odoo and sets up DI.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _login() async {
    setState(() { _loading = true; _error = null; });

    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/web/session/authenticate'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'jsonrpc': '2.0',
          'method': 'call',
          'params': {
            'db': AppConfig.database,
            'login': _emailCtrl.text.trim(),
            'password': _passCtrl.text,
          },
        }),
      );

      // Extract session_id from Set-Cookie header
      // On Android, http package may split multiple Set-Cookie headers with commas
      final rawCookie = response.headers['set-cookie'] ?? '';
      debugPrint('[Login] Set-Cookie raw: ${rawCookie.substring(0, rawCookie.length.clamp(0, 100))}');

      // Match session_id= followed by any non-semicolon chars (no length restriction)
      final sessionId = RegExp(r'session_id=([^;,\s]+)').firstMatch(rawCookie)?.group(1);
      debugPrint('[Login] session_id extracted: length=${sessionId?.length} value=${sessionId?.substring(0, sessionId.length.clamp(0, 12))}...');

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body.containsKey('error')) {
        setState(() { _error = body['error']['message'] as String; _loading = false; });
        return;
      }

      if (sessionId == null || sessionId.isEmpty) {
        setState(() { _error = 'Login failed — no session_id in Set-Cookie header'; _loading = false; });
        return;
      }

      // Initialize DI with the session cookie
      setupCallDependencies(sessionCookie: 'session_id=$sessionId');

      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const ChannelPickerPage()),
        );
      }
    } catch (e) {
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('FixGlass — Login')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Server: ${AppConfig.baseUrl}', style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 24),
            TextField(controller: _emailCtrl, decoration: const InputDecoration(labelText: 'Email')),
            const SizedBox(height: 12),
            TextField(controller: _passCtrl, decoration: const InputDecoration(labelText: 'Password'), obscureText: true),
            const SizedBox(height: 24),
            if (_error != null) Text(_error!, style: const TextStyle(color: Colors.red)),
            ElevatedButton(
              onPressed: _loading ? null : _login,
              child: _loading ? const CircularProgressIndicator() : const Text('Login'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Simple channel picker to test calls
class ChannelPickerPage extends StatefulWidget {
  const ChannelPickerPage({super.key});

  @override
  State<ChannelPickerPage> createState() => _ChannelPickerPageState();
}

class _ChannelPickerPageState extends State<ChannelPickerPage> {
  final _channelCtrl = TextEditingController(text: '${AppConfig.testChannelId}');

  void _startCall({required bool withVideo}) async {
    final channelId = int.tryParse(_channelCtrl.text);
    if (channelId == null) return;

    // Show permission rationale dialog before requesting
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _PermissionsDialog(withVideo: withVideo),
    );
    if (confirmed != true) return;

    // Request permissions
    final permissions = [Permission.microphone];
    if (withVideo) permissions.add(Permission.camera);
    final results = await permissions.request();

    if (results[Permission.microphone] != PermissionStatus.granted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Microphone permission is required')),
        );
      }
      return;
    }

    if (mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CallPage(
            channelId: channelId,
            withVideo: withVideo,
            cubit: sl<CallCubit>(),
            repository: sl<CallRepository>(),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Start Call')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            TextField(
              controller: _channelCtrl,
              decoration: const InputDecoration(labelText: 'Channel ID'),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                ElevatedButton.icon(
                  onPressed: () => _startCall(withVideo: false),
                  icon: const Icon(Icons.call),
                  label: const Text('Voice'),
                ),
                ElevatedButton.icon(
                  onPressed: () => _startCall(withVideo: true),
                  icon: const Icon(Icons.videocam),
                  label: const Text('Video'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PermissionsDialog extends StatelessWidget {
  final bool withVideo;
  const _PermissionsDialog({required this.withVideo});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Icon(withVideo ? Icons.videocam : Icons.call, color: Colors.blue),
          const SizedBox(width: 8),
          Text(withVideo ? 'Video Call' : 'Voice Call'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('FixGlass needs access to:'),
          const SizedBox(height: 12),
          _PermissionRow(icon: Icons.mic, label: 'Microphone', description: 'To transmit your voice'),
          if (withVideo) ...[
            const SizedBox(height: 8),
            _PermissionRow(icon: Icons.videocam, label: 'Camera', description: 'To transmit your video'),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Allow & Continue'),
        ),
      ],
    );
  }
}

class _PermissionRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String description;
  const _PermissionRow({required this.icon, required this.label, required this.description});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: Colors.blue),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(description, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
      ],
    );
  }
}
