import 'dart:convert';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

class NotificationService {
  // วาง Key pair จาก Firebase Console > Cloud Messaging > Web Push certificates
  static const String _webVapidKey = 'BN0VdNCWwWwtRBPlA2bJJe84wkdLZ-fqfCogRZrLX-bXlTuNYutbNITOyateiq6Lthf6AVCm3euZRpzXiEv0wvU';

  static Future<String?> registerAndGetToken({
    required String baseUrl,
    required String moodleToken,
  }) async {
    final messaging = FirebaseMessaging.instance;

    final settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (settings.authorizationStatus != AuthorizationStatus.authorized) {
      return null;
    }

    final fcmToken = await messaging.getToken(
      vapidKey: kIsWeb ? _webVapidKey : null,
    );
    if (fcmToken == null) return null;

    final res = await http.post(
      Uri.parse('$baseUrl/api/notifications/register'),
      headers: {
        'Authorization': 'Bearer $moodleToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'fcmToken': fcmToken}),
    );

    if (res.statusCode != 200) {
      throw Exception('ลงทะเบียนแจ้งเตือนไม่สำเร็จ (${res.statusCode})');
    }
    return fcmToken;
  }

  static Future<void> sendTestPush({
    required String baseUrl,
    required String moodleToken,
    required String fcmToken,
  }) async {
    final res = await http.post(
      Uri.parse('$baseUrl/api/notifications/test'),
      headers: {
        'Authorization': 'Bearer $moodleToken',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'fcmToken': fcmToken}),
    );
    if (res.statusCode != 200) {
      throw Exception('ส่งแจ้งเตือนทดสอบไม่สำเร็จ (${res.statusCode})');
    }
  }

  static void listenForeground(BuildContext context) {
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      final title = message.notification?.title ?? 'แจ้งเตือนใหม่';
      final body = message.notification?.body ?? '';
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$title\n$body'),
            duration: const Duration(seconds: 5),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    });
  }
}
