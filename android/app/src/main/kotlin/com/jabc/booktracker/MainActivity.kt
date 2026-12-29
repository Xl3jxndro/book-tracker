package com.jabc.booktracker

import android.content.Intent
import android.os.Bundle
import androidx.activity.enableEdgeToEdge
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class MainActivity : FlutterFragmentActivity() {

    companion object {
        private const val APP_CHANNEL = "com.jabc.booktracker/app"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Android recupera la app (la había cerrado para liberar memoria) con
        // la acción con la que se abrió aquella vez: ya se atendió, no se repite
        if (savedInstanceState != null && intent?.action == HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION) {
            intent = Intent(this, MainActivity::class.java).setAction(Intent.ACTION_MAIN)
        }
        super.onCreate(savedInstanceState)
        // De borde a borde también antes de Android 15. Después de super: Flutter
        // cambia ahí el tema de arranque, y esto ya crea la vista de la ventana.
        enableEdgeToEdge()
    }

    /**
     * Toque en el widget o en una notificación con la app ya en recientes. Si
     * Android había cerrado el proceso, esto llega antes de que Flutter pueda
     * escucharlo: al guardarlo, Flutter lo lee como la acción de apertura.
     */
    override fun onNewIntent(intent: Intent) {
        setIntent(intent)
        super.onNewIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Registramos la fábrica de anuncios nativos
        val factory = ListTileNativeAdFactory(this)
        GoogleMobileAdsPlugin.registerNativeAdFactory(flutterEngine, "listTile", factory)

        // "Atrás" en la pantalla de bloqueo: minimiza la app (como el sistema
        // en la pantalla principal) sin cerrarla ni perder dónde estaba.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "moveToBackground" -> result.success(moveTaskToBack(true))
                    else -> result.notImplemented()
                }
            }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)

        // Limpiamos la fábrica para evitar fugas de memoria
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "listTile")
    }
}
