package com.example.asistente_personal

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.core.app.ActivityCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "asistente/notificaciones"
    private var methodChannel: MethodChannel? = null
    private var abrirChatPendiente = false

    private val chatUpdateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            methodChannel?.invokeMethod("recargarChatLocal", null)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        solicitarPermisoNotificaciones()
        verificarIntentNotificacion(intent)

        val filter = IntentFilter(NotificationReceiver.ACTION_CHAT_ACTUALIZADO)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(chatUpdateReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(chatUpdateReceiver, filter)
        }
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(chatUpdateReceiver)
        } catch (_: Exception) {}
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        methodChannel?.invokeMethod("recargarChatLocal", null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (verificarIntentNotificacion(intent)) {
            methodChannel?.invokeMethod("abrirChatDesdeNotificacion", null)
            abrirChatPendiente = false
        }
    }

    private fun verificarIntentNotificacion(intent: Intent?): Boolean {
        if (intent?.getBooleanExtra("abrir_chat", false) == true) {
            abrirChatPendiente = true
            intent.removeExtra("abrir_chat")
            return true
        }
        return false
    }

    private fun solicitarPermisoNotificaciones() {
        if (Build.VERSION.SDK_INT >= 33) {
            if (ActivityCompat.checkSelfPermission(
                    this,
                    "android.permission.POST_NOTIFICATIONS"
                ) != PackageManager.PERMISSION_GRANTED
            ) {
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf("android.permission.POST_NOTIFICATIONS"),
                    101
                )
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "mostrarNotificacion" -> {
                    val titulo = call.argument<String>("titulo") ?: "Asistente Personal"
                    val cuerpo = call.argument<String>("cuerpo") ?: "Nuevo mensaje en tu chat IA"
                    NotificationReceiver.lanzarNotificacionChat(
                        this,
                        titulo,
                        cuerpo,
                        (System.currentTimeMillis() % 10000).toInt()
                    )
                    result.success(true)
                }
                "sincronizarProgramaciones" -> {
                    val ips = call.argument<List<String>>("ips") ?: emptyList()
                    val port = call.argument<String>("port") ?: "5000"
                    val notifsJson = call.argument<String>("notificaciones_json") ?: "[]"
                    val tareasJson = call.argument<String>("tareas_json") ?: "[]"
                    NotificationReceiver.reprogramarTodo(this, ips, port, notifsJson, tareasJson)
                    result.success(true)
                }
                "consumirAperturaChat" -> {
                    val abrir = abrirChatPendiente
                    abrirChatPendiente = false
                    result.success(abrir)
                }
                else -> result.notImplemented()
            }
        }
    }
}