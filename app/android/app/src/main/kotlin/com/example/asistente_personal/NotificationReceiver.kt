package com.example.asistente_personal

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

class NotificationReceiver : BroadcastReceiver() {

    companion object {
        const val PREFS_NAME = "asistente_notif_prefs"
        const val ACTION_DISPARAR_NOTIF = "com.example.asistente_personal.DISPARAR_NOTIF"
        const val ACTION_DISPARAR_TAREA_15M = "com.example.asistente_personal.DISPARAR_TAREA_15M"
        const val ACTION_CHAT_ACTUALIZADO = "com.example.asistente_personal.CHAT_ACTUALIZADO"
        const val CHANNEL_ID = "asistente_ia_chat_channel"

        fun reprogramarTodo(
            context: Context,
            ips: List<String>,
            port: String,
            notificacionesJson: String,
            tareasJson: String
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

            // 1. Cancelar disparadores anteriores para evitar duplicados
            val antiguosCodigos = prefs.getStringSet("request_codes", emptySet()) ?: emptySet()
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            for (codeStr in antiguosCodigos) {
                val parts = codeStr.split("|")
                if (parts.size == 2) {
                    val code = parts[0].toIntOrNull() ?: continue
                    val action = parts[1]
                    val i = Intent(context, NotificationReceiver::class.java).apply {
                        this.action = action
                    }
                    val pi = PendingIntent.getBroadcast(
                        context,
                        code,
                        i,
                        PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
                    )
                    if (pi != null) {
                        alarmManager.cancel(pi)
                        pi.cancel()
                    }
                }
            }

            // 2. Guardar configuración actual para sobrevivir a reinicios
            val nuevosCodigos = mutableSetOf<String>()
            val ahoraMs = System.currentTimeMillis()

            // 3. Programar notificaciones personalizadas
            try {
                val arrNotifs = JSONArray(notificacionesJson)
                for (idx in 0 until arrNotifs.length()) {
                    val n = arrNotifs.getJSONObject(idx)
                    if (!n.optBoolean("activa", true)) continue
                    val id = n.optString("id", "n_$idx")
                    val titulo = n.optString("titulo", "Notificación")
                    val fecha = n.optString("fecha", "Todos los días")
                    val hora = n.optString("hora", "08:00")
                    val instruccion = n.optString("instruccion", titulo)

                    val triggerMs = calcularProximoDisparoNotif(fecha, hora, ahoraMs) ?: continue
                    val reqCode = ("notif_$id").hashCode()
                    val intent = Intent(context, NotificationReceiver::class.java).apply {
                        action = ACTION_DISPARAR_NOTIF
                        putExtra("notif_id", id)
                        putExtra("titulo", titulo)
                        putExtra("fecha", fecha)
                        putExtra("hora", hora)
                        putExtra("instruccion", instruccion)
                    }
                    programarDisparoSilencioso(alarmManager, context, reqCode, triggerMs, intent)
                    nuevosCodigos.add("$reqCode|$ACTION_DISPARAR_NOTIF")
                }
            } catch (_: Exception) {}

            // 4. Programar avisos 15 minutos antes de cada tarea pendiente con hora
            try {
                val arrTareas = JSONArray(tareasJson)
                for (idx in 0 until arrTareas.length()) {
                    val t = arrTareas.getJSONObject(idx)
                    val estado = t.optString("estado", "pendiente").lowercase()
                    if (estado == "completada" || estado == "completado" || estado == "hecha") continue

                    val id = t.optString("id", "t_$idx")
                    val titulo = t.optString("titulo", "Tarea pendiente")
                    val fechaLimite = t.optString("fecha_limite", "").trim()
                    val hora = t.optString("hora", "").trim()
                    val etiqueta = t.optString("etiqueta", "Personal").trim()

                    val triggerMs = calcularDisparo15MinAntes(fechaLimite, hora, ahoraMs) ?: continue
                    val reqCode = ("tarea15_$id").hashCode()
                    val intent = Intent(context, NotificationReceiver::class.java).apply {
                        action = ACTION_DISPARAR_TAREA_15M
                        putExtra("tarea_id", id)
                        putExtra("titulo", titulo)
                        putExtra("hora", hora)
                        putExtra("etiqueta", etiqueta)
                    }
                    programarDisparoSilencioso(alarmManager, context, reqCode, triggerMs, intent)
                    nuevosCodigos.add("$reqCode|$ACTION_DISPARAR_TAREA_15M")
                }
            } catch (_: Exception) {}

            prefs.edit()
                .putString("ips", ips.joinToString(","))
                .putString("port", port)
                .putString("notificaciones_json", notificacionesJson)
                .putString("tareas_json", tareasJson)
                .putStringSet("request_codes", nuevosCodigos)
                .apply()
        }

        private fun programarDisparoSilencioso(
            alarmManager: AlarmManager,
            context: Context,
            reqCode: Int,
            triggerMs: Long,
            intent: Intent
        ) {
            val pi = PendingIntent.getBroadcast(
                context,
                reqCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !alarmManager.canScheduleExactAlarms()) {
                    alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerMs, pi)
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerMs, pi)
                } else {
                    alarmManager.setExact(AlarmManager.RTC_WAKEUP, triggerMs, pi)
                }
            } catch (_: SecurityException) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerMs, pi)
                } else {
                    alarmManager.set(AlarmManager.RTC_WAKEUP, triggerMs, pi)
                }
            }
        }

        private fun calcularProximoDisparoNotif(fecha: String, hora: String, ahoraMs: Long): Long? {
            val partesHora = hora.trim().split(":")
            if (partesHora.size < 2) return null
            val hh = partesHora[0].toIntOrNull() ?: return null
            val mm = partesHora[1].toIntOrNull() ?: return null

            val cal = Calendar.getInstance()
            val fLower = fecha.trim().lowercase()

            if (fLower == "todos los días" || fLower == "todos los dias" || fLower.isEmpty()) {
                cal.set(Calendar.HOUR_OF_DAY, hh)
                cal.set(Calendar.MINUTE, mm)
                cal.set(Calendar.SECOND, 0)
                cal.set(Calendar.MILLISECOND, 0)
                if (cal.timeInMillis <= ahoraMs + 2000) {
                    cal.add(Calendar.DAY_OF_YEAR, 1)
                }
                return cal.timeInMillis
            }

            // Fecha exacta dd/MM/yyyy o yyyy-MM-dd
            val partesFecha = fecha.trim().split("/", "-")
            if (partesFecha.size == 3) {
                val p0 = partesFecha[0].toIntOrNull() ?: return null
                val p1 = partesFecha[1].toIntOrNull() ?: return null
                val p2 = partesFecha[2].toIntOrNull() ?: return null
                val anio = if (p0 > 1900) p0 else p2
                val mes = p1
                val dia = if (p0 > 1900) p2 else p0

                cal.set(anio, mes - 1, dia, hh, mm, 0)
                cal.set(Calendar.MILLISECOND, 0)
                if (cal.timeInMillis > ahoraMs) {
                    return cal.timeInMillis
                }
            }
            return null
        }

        private fun calcularDisparo15MinAntes(fechaLimite: String, hora: String, ahoraMs: Long): Long? {
            if (fechaLimite.isEmpty() || hora.isEmpty() || hora.lowercase().contains("no especificada")) return null
            val partesHora = hora.trim().split(":")
            if (partesHora.size < 2) return null
            val hh = partesHora[0].toIntOrNull() ?: return null
            val mm = partesHora[1].toIntOrNull() ?: return null

            val fechaSolo = fechaLimite.trim().split(" ").first()
            val partesFecha = fechaSolo.split("-", "/")
            if (partesFecha.size != 3) return null
            val p0 = partesFecha[0].toIntOrNull() ?: return null
            val p1 = partesFecha[1].toIntOrNull() ?: return null
            val p2 = partesFecha[2].toIntOrNull() ?: return null
            val anio = if (p0 > 1900) p0 else p2
            val mes = p1
            val dia = if (p0 > 1900) p2 else p0

            val cal = Calendar.getInstance()
            cal.set(anio, mes - 1, dia, hh, mm, 0)
            cal.set(Calendar.MILLISECOND, 0)
            cal.add(Calendar.MINUTE, -15)

            return if (cal.timeInMillis > ahoraMs) cal.timeInMillis else null
        }

        fun lanzarNotificacionChat(context: Context, titulo: String, cuerpo: String, notifIdInt: Int) {
            val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Mensajes del Asistente IA",
                    NotificationManager.IMPORTANCE_HIGH
                )
                manager.createNotificationChannel(channel)
            }

            val tapIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NEW_TASK
                putExtra("abrir_chat", true)
            }

            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }

            val pendingIntent = PendingIntent.getActivity(context, notifIdInt, tapIntent, pendingFlags)

            val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(context.applicationInfo.icon)
                .setContentTitle(titulo)
                .setContentText(cuerpo)
                .setStyle(NotificationCompat.BigTextStyle().bigText(cuerpo))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .build()

            manager.notify(notifIdInt, notification)
        }

        fun guardarMensajeEnChatLocal(
            context: Context,
            texto: String,
            accion: String,
            tituloAccion: String
        ) {
            try {
                val file = File(context.cacheDir, "historial_chat_local_v1.json")
                val arr = if (file.exists()) {
                    try {
                        JSONArray(file.readText(Charsets.UTF_8))
                    } catch (_: Exception) {
                        JSONArray()
                    }
                } else {
                    JSONArray()
                }

                val horaStr = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())
                val nuevo = JSONObject().apply {
                    put("esUsuario", false)
                    put("texto", texto)
                    put("accion", accion)
                    put("titulo_accion", tituloAccion)
                    put("hora", horaStr)
                }
                arr.put(nuevo)
                file.writeText(arr.toString(), Charsets.UTF_8)

                val updateIntent = Intent(ACTION_CHAT_ACTUALIZADO).apply {
                    setPackage(context.packageName)
                }
                context.sendBroadcast(updateIntent)
            } catch (_: Exception) {}
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return

        if (action == Intent.ACTION_BOOT_COMPLETED) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val ips = prefs.getString("ips", "")?.split(",")?.filter { it.isNotBlank() } ?: emptyList()
            val port = prefs.getString("port", "5000") ?: "5000"
            val notifs = prefs.getString("notificaciones_json", "[]") ?: "[]"
            val tareas = prefs.getString("tareas_json", "[]") ?: "[]"
            reprogramarTodo(context, ips, port, notifs, tareas)
            return
        }

        val pendingResult = goAsync()
        Thread {
            try {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val ips = prefs.getString("ips", "100.66.8.5,192.168.1.23")
                    ?.split(",")?.filter { it.isNotBlank() } ?: listOf("100.66.8.5", "192.168.1.23")
                val port = prefs.getString("port", "5000") ?: "5000"

                if (action == ACTION_DISPARAR_NOTIF) {
                    val notifId = intent.getStringExtra("notif_id") ?: ""
                    val titulo = intent.getStringExtra("titulo") ?: "Notificación"
                    val fecha = intent.getStringExtra("fecha") ?: "Todos los días"
                    val hora = intent.getStringExtra("hora") ?: "08:00"
                    val instruccion = intent.getStringExtra("instruccion") ?: titulo

                    var textoFinal = instruccion
                    var tituloFinal = titulo

                    // Pedir al Nothing Phone que genere el contenido real con Qwen
                    for (ip in ips) {
                        try {
                            val conn = (URL("http://$ip:$port/api/ejecutar_notificacion/$notifId").openConnection() as HttpURLConnection).apply {
                                requestMethod = "GET"
                                connectTimeout = 4000
                                readTimeout = 35000
                            }
                            if (conn.responseCode == 200) {
                                val raw = conn.inputStream.bufferedReader(Charsets.UTF_8).readText()
                                val json = JSONObject(raw)
                                val resp = json.optString("respuesta", "").trim()
                                val tit = json.optString("titulo", "").trim()
                                if (resp.isNotEmpty()) textoFinal = resp
                                if (tit.isNotEmpty()) tituloFinal = tit
                                conn.disconnect()
                                break
                            }
                            conn.disconnect()
                        } catch (_: Exception) {}
                    }

                    guardarMensajeEnChatLocal(
                        context,
                        textoFinal,
                        "notificacion_programada_msg",
                        tituloFinal
                    )
                    lanzarNotificacionChat(
                        context,
                        tituloFinal,
                        textoFinal,
                        ("notif_$notifId").hashCode()
                    )

                    // Si es diaria, reprogramar automáticamente para mañana
                    if (fecha.lowercase().contains("todos")) {
                        val notifs = prefs.getString("notificaciones_json", "[]") ?: "[]"
                        val tareas = prefs.getString("tareas_json", "[]") ?: "[]"
                        reprogramarTodo(context, ips, port, notifs, tareas)
                    }
                } else if (action == ACTION_DISPARAR_TAREA_15M) {
                    val tareaId = intent.getStringExtra("tarea_id") ?: ""
                    val tituloTarea = intent.getStringExtra("titulo") ?: "Tarea pendiente"
                    val horaTarea = intent.getStringExtra("hora") ?: ""
                    val etiqueta = intent.getStringExtra("etiqueta") ?: "Personal"

                    val tituloNotif = "En 15 min: $tituloTarea"
                    var textoFinal = "En 15 minutos tienes la tarea '$tituloTarea' ($etiqueta) a las $horaTarea."

                    // Intentar redactarlo con el estilo del usuario desde el Nothing Phone
                    for (ip in ips) {
                        try {
                            val conn = (URL("http://$ip:$port/api/aviso_tarea").openConnection() as HttpURLConnection).apply {
                                requestMethod = "POST"
                                setRequestProperty("Content-Type", "application/json; charset=utf-8")
                                doOutput = true
                                connectTimeout = 3500
                                readTimeout = 15000
                            }
                            val body = JSONObject().apply {
                                put("titulo", tituloTarea)
                                put("hora", horaTarea)
                                put("etiqueta", etiqueta)
                            }
                            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
                            if (conn.responseCode == 200) {
                                val raw = conn.inputStream.bufferedReader(Charsets.UTF_8).readText()
                                val json = JSONObject(raw)
                                val resp = json.optString("respuesta", "").trim()
                                if (resp.isNotEmpty()) textoFinal = resp
                                conn.disconnect()
                                break
                            }
                            conn.disconnect()
                        } catch (_: Exception) {}
                    }

                    guardarMensajeEnChatLocal(
                        context,
                        textoFinal,
                        "aviso_tarea",
                        tituloNotif
                    )
                    lanzarNotificacionChat(
                        context,
                        tituloNotif,
                        textoFinal,
                        ("tarea15_$tareaId").hashCode()
                    )
                }
            } finally {
                pendingResult.finish()
            }
        }.start()
    }
}