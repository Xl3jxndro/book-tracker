import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_widget_sync.dart';

/// Permiso para la notificación de la sesión: se pide una sola vez, al empezar
/// la primera sesión (ahí se entiende para qué es).
class SessionNotificationPermission {
  static const askedPrefsKey = 'session_notification_asked';

  /// Devuelve true solo si se acaba de conceder.
  static Future<bool> requestOnce() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!(prefs.getBool(HomeWidgetSync.sessionNotificationPrefsKey) ?? true)) return false;
      if (prefs.getBool(askedPrefsKey) ?? false) return false;
      await prefs.setBool(askedPrefsKey, true);
      if (await Permission.notification.isGranted) return false;
      return (await Permission.notification.request()).isGranted;
    } catch (e) {
      debugPrint('Permiso para la notificación de la sesión: $e');
      return false;
    }
  }
}
