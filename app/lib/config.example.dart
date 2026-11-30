class Config {
  // IP de Tailscale (acceso desde cualquier lugar) e IP Wi-Fi local fija
  static const String tailscaleIp = "100.xxx.xxx.xxx";
  static const String localWifiIp = "192.168.1.xx";
  static const String port = "5000";

  static String activeIp = tailscaleIp;

  static String get baseUrl => "http://$activeIp:$port/api";
  static String get healthUrl => "$baseUrl/health";
  static String get mensajeUrl => "$baseUrl/mensaje";
  static String get tareasUrl => "$baseUrl/tareas";
  static String get diarioUrl => "$baseUrl/diario";
  static String get memoriaUrl => "$baseUrl/memoria";
}