import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config.dart';

class ApiService {
  static String get notificacionesUrl =>
      "http://${Config.activeIp}:${Config.port}/api/notificaciones";

  static String get periodicasUrl =>
      "http://${Config.activeIp}:${Config.port}/api/tareas_periodicas";

  static Future<bool> checkHealth() async {
    try {
      final res = await http
          .get(Uri.parse(Config.healthUrl))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode == 200) return true;
    } catch (_) {}

    final ipAlternativa = Config.activeIp == Config.tailscaleIp
        ? Config.localWifiIp
        : Config.tailscaleIp;
    try {
      final urlAlt = "http://$ipAlternativa:${Config.port}/api/health";
      final resAlt = await http
          .get(Uri.parse(urlAlt))
          .timeout(const Duration(seconds: 3));
      if (resAlt.statusCode == 200) {
        Config.activeIp = ipAlternativa;
        return true;
      }
    } catch (_) {}

    return false;
  }

  static Future<dynamic> enviarMensaje(String texto) async {
    final response = await http.post(
      Uri.parse(Config.mensajeUrl),
      headers: {"Content-Type": "application/json; charset=utf-8"},
      body: jsonEncode({"texto": texto, "tipo_entrada": "Texto"}),
    );

    if (response.statusCode == 200) {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } else {
      throw Exception("Error del servidor: ${response.statusCode}");
    }
  }

  // ================= NOTIFICACIONES =================
  static Future<List<dynamic>> obtenerNotificaciones() async {
    try {
      final response = await http.get(Uri.parse(notificacionesUrl));
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      }
    } catch (_) {}
    return [];
  }

  static Future<bool> crearNotificacion(Map datos) async {
    try {
      final response = await http.post(
        Uri.parse(notificacionesUrl),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> actualizarNotificacion(String id, Map datos) async {
    try {
      final response = await http.patch(
        Uri.parse("$notificacionesUrl/$id"),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> eliminarNotificacion(String id) async {
    try {
      final response = await http.delete(Uri.parse("$notificacionesUrl/$id"));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  static Future<dynamic> ejecutarNotificacionAhora(String id) async {
    try {
      final url =
          "http://${Config.activeIp}:${Config.port}/api/ejecutar_notificacion/$id";
      final response = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 40));
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        if (data is Map && data['hay_notificacion'] == true) {
          return data;
        }
      }
    } catch (_) {}
    return null;
  }

  // ================= TAREAS PERIÓDICAS =================
  static Future<List<dynamic>> obtenerTareasPeriodicas() async {
    try {
      final response = await http.get(Uri.parse(periodicasUrl));
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      }
    } catch (_) {}
    return [];
  }

  static Future<bool> crearTareaPeriodica(Map datos) async {
    try {
      final response = await http.post(
        Uri.parse(periodicasUrl),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> actualizarTareaPeriodica(String id, Map datos) async {
    try {
      final response = await http.patch(
        Uri.parse("$periodicasUrl/$id"),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> eliminarTareaPeriodica(String id) async {
    try {
      final response = await http.delete(Uri.parse("$periodicasUrl/$id"));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  // ================= TAREAS =================
  static Future<List<dynamic>> obtenerTareas() async {
    try {
      final response = await http.get(Uri.parse(Config.tareasUrl));
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      }
    } catch (_) {}
    return [];
  }

  static Future<bool> crearTarea(Map datos) async {
    try {
      final response = await http.post(
        Uri.parse(Config.tareasUrl),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> actualizarEstadoTarea(
    String id,
    String nuevoEstado, {
    String? etiqueta,
  }) async {
    return actualizarTarea(id, {
      "estado": nuevoEstado,
      if (etiqueta != null && etiqueta.isNotEmpty) "etiqueta": etiqueta,
    });
  }

  static Future<bool> actualizarTarea(
    String id,
    Map datos,
  ) async {
    try {
      final response = await http.patch(
        Uri.parse("${Config.tareasUrl}/$id"),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> eliminarTarea(String id) async {
    try {
      final response = await http.delete(Uri.parse("${Config.tareasUrl}/$id"));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  // ================= DIARIO =================
  static Future<List<dynamic>> obtenerDiario() async {
    try {
      final response = await http.get(Uri.parse(Config.diarioUrl));
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      }
    } catch (_) {}
    return [];
  }

  static Future<bool> actualizarDiario(
    String id,
    Map datos,
  ) async {
    try {
      final response = await http.patch(
        Uri.parse("${Config.diarioUrl}/$id"),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> eliminarDiario(String id) async {
    try {
      final response = await http.delete(Uri.parse("${Config.diarioUrl}/$id"));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }

  // ================= MEMORIA =================
  static Future<List<dynamic>> obtenerMemoria() async {
    try {
      final response = await http.get(Uri.parse(Config.memoriaUrl));
      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes)) as List<dynamic>;
      }
    } catch (_) {}
    return [];
  }

  static Future<bool> crearMemoria(String categoria, String contenido) async {
    try {
      final response = await http.post(
        Uri.parse(Config.memoriaUrl),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode({
          "categoria": categoria,
          "contenido": contenido,
          "activa": true,
        }),
      );
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> actualizarMemoria(
    String id,
    Map datos,
  ) async {
    try {
      final response = await http.patch(
        Uri.parse("${Config.memoriaUrl}/$id"),
        headers: {"Content-Type": "application/json; charset=utf-8"},
        body: jsonEncode(datos),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> eliminarMemoria(String id) async {
    try {
      final response = await http.delete(Uri.parse("${Config.memoriaUrl}/$id"));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (_) {
      return false;
    }
  }
}