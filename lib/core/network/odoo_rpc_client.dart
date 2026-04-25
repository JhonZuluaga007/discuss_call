import 'dart:convert';
import 'package:http/http.dart' as http;

class OdooRpcException implements Exception {
  final String message;
  final int? code;
  const OdooRpcException(this.message, {this.code});

  @override
  String toString() => 'OdooRpcException($code): $message';
}

class OdooRpcClient {
  final String baseUrl;
  final String sessionCookie; // 'session_id=<value>'
  final http.Client _client;

  OdooRpcClient({
    required this.baseUrl,
    required this.sessionCookie,
    http.Client? client,
  }) : _client = client ?? http.Client();

  Future<dynamic> call(String endpoint, Map<String, dynamic> params) async {
    final response = await _client.post(
      Uri.parse('$baseUrl$endpoint'),
      headers: {
        'Content-Type': 'application/json',
        'Cookie': sessionCookie,
      },
      body: jsonEncode({
        'jsonrpc': '2.0',
        'method': 'call',
        'id': DateTime.now().millisecondsSinceEpoch,
        'params': params,
      }),
    );

    final data = jsonDecode(response.body) as Map<String, dynamic>;

    if (data.containsKey('error')) {
      final error = data['error'] as Map<String, dynamic>;
      throw OdooRpcException(
        error['message'] as String? ?? 'Unknown error',
        code: error['code'] as int?,
      );
    }

    return data['result'];
  }

  void dispose() => _client.close();
}
