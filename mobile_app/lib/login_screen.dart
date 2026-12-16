import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:webview_flutter/webview_flutter.dart';

class LoginScreen extends StatefulWidget {
  final VoidCallback onLoginSuccess;
  const LoginScreen({super.key, required this.onLoginSuccess});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _storage = const FlutterSecureStorage();
  final _tokenController = TextEditingController();
  WebViewController? _webController;
  bool _showWebView = false;

  // แกะ wstoken จากทั้งลิงก์ moodlemobile://token=... หรือ token 32 ตัวตรงๆ
  String? _extractWsToken(String input) {
    final trimmed = input.trim();
    if (trimmed.contains('token=')) {
      final base64Part = trimmed.split('token=').last;
      final decoded = utf8.decode(base64Decode(base64Part));
      final parts = decoded.split(':::');
      return parts.length >= 2 ? parts[1] : null;
    }
    return trimmed.length == 32 ? trimmed : null;
  }

  Future<void> _saveAndContinue(String rawInput) async {
    final token = _extractWsToken(rawInput);
    if (token == null || token.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('รูปแบบ Token ไม่ถูกต้อง กรุณาลองใหม่')),
      );
      return;
    }
    await _storage.write(key: 'moodle_token', value: token);
    widget.onLoginSuccess();
  }

  void _startMobileSsoLogin() {
    final passport = Random().nextInt(999999).toString();
    final ssoUrl =
        'https://lms.psu.ac.th/admin/tool/mobile/launch.php?service=moodle_mobile_app&passport=$passport&urlscheme=moodlemobile';

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (request.url.startsWith('moodlemobile://token=')) {
              _saveAndContinue(request.url);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(ssoUrl));

    setState(() {
      _webController = controller;
      _showWebView = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_showWebView && _webController != null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('เข้าสู่ระบบ PSU Passport'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => _showWebView = false),
          ),
        ),
        body: WebViewWidget(controller: _webController!),
      );
    }

    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.school, size: 72, color: Colors.indigo),
                const SizedBox(height: 16),
                const Text('MyLMS Notifier', style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text('เข้าสู่ระบบด้วยบัญชี LMSPSU เพื่อดูงานและรับแจ้งเตือน', textAlign: TextAlign.center),
                const SizedBox(height: 24),
                if (!kIsWeb)
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.login),
                      label: const Text('เข้าสู่ระบบด้วย PSU Passport'),
                      onPressed: _startMobileSsoLogin,
                    ),
                  )
                else ...[
                  TextField(
                    controller: _tokenController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'วาง wstoken (32 ตัว) หรือลิงก์ moodlemobile://',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => _saveAndContinue(_tokenController.text),
                      child: const Text('เข้าสู่ระบบ (โหมดทดสอบ Web)'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
