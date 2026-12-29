import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/home_widget_sync.dart';

/// Ajuste "Sesión en la pantalla de bloqueo" (activado por defecto).
class SessionNotificationNotifier extends Notifier<bool> {
  @override
  bool build() {
    _load();
    return true;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (ref.mounted) state = prefs.getBool(HomeWidgetSync.sessionNotificationPrefsKey) ?? true;
  }

  /// Al activarlo pide el permiso si hace falta. Devuelve el estado final.
  Future<bool> setEnabled(bool enabled) async {
    if (enabled) {
      final status = await Permission.notification.request();
      if (status.isPermanentlyDenied) await openAppSettings();
      if (!status.isGranted) return false;
    }
    state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(HomeWidgetSync.sessionNotificationPrefsKey, enabled);
    await HomeWidgetSync.refresh(); // aparece o desaparece al momento
    return enabled;
  }
}

final sessionNotificationProvider =
    NotifierProvider<SessionNotificationNotifier, bool>(SessionNotificationNotifier.new);
