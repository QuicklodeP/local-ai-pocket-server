import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'config.dart';
import 'services/api_services.dart';

void main() {
  runApp(const AsistentePersonalApp());
}

class NotificacionesBridge {
  static const MethodChannel _channel =
      MethodChannel('asistente/notificaciones');

  static void configurarListeners({
    required VoidCallback onAbrirChat,
    required VoidCallback onRecargarChat,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'abrirChatDesdeNotificacion') {
        onAbrirChat();
        onRecargarChat();
      } else if (call.method == 'recargarChatLocal') {
        onRecargarChat();
      }
    });
  }

  static Future<bool> consumirAperturaInicial() async {
    try {
      final res = await _channel.invokeMethod('consumirAperturaChat');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> mostrarNotificacionSistema(
    String titulo,
    String cuerpo,
  ) async {
    try {
      await _channel.invokeMethod('mostrarNotificacion', {
        'titulo': titulo,
        'cuerpo': cuerpo,
      });
    } catch (_) {}
  }

  static Future<void> sincronizarTodoConAndroid() async {
    try {
      final notifs = await ApiService.obtenerNotificaciones();
      final tareas = await ApiService.obtenerTareas();
      final List<String> ips = [
        Config.activeIp,
        if (Config.activeIp != Config.tailscaleIp) Config.tailscaleIp,
        if (Config.activeIp != Config.localWifiIp) Config.localWifiIp,
      ];

      await _channel.invokeMethod('sincronizarProgramaciones', {
        'ips': ips,
        'port': Config.port.toString(),
        'notificaciones_json': jsonEncode(notifs),
        'tareas_json': jsonEncode(tareas),
      });
    } catch (_) {}
  }
}

class ChatStorageHelper {
  static final ValueNotifier<int> chatUpdateNotifier = ValueNotifier<int>(0);

  static Future<File> obtenerArchivo() async {
    final dir = Directory.systemTemp;
    return File('${dir.path}/historial_chat_local_v1.json');
  }

  static Future<List<dynamic>> leerMensajes() async {
    try {
      final file = await obtenerArchivo();
      if (await file.exists()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw) as List<dynamic>;
        return decoded.map((e) => Map.from(e as Map)).toList();
      }
    } catch (_) {}
    return [
      {
        'esUsuario': false,
        'texto':
            'Sistema local Qwen 2.5 activo. Escribe tus tareas (puntuales o periódicas), usa /recordar para el diario o /notificacion para programar un aviso.',
        'accion': '',
        'titulo_accion': '',
        'hora': DateFormat('HH:mm').format(DateTime.now()),
      }
    ];
  }

  static Future<void> guardarMensajes(List<dynamic> mensajes) async {
    try {
      final file = await obtenerArchivo();
      await file.writeAsString(jsonEncode(mensajes));
      chatUpdateNotifier.value++;
    } catch (_) {}
  }

  static Future<void> agregarMensajeAlHistorial(Map nuevoMensaje) async {
    final lista = await leerMensajes();
    lista.add(nuevoMensaje);
    await guardarMensajes(lista);
  }
}

class AsistentePersonalApp extends StatelessWidget {
  const AsistentePersonalApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Asistente IA',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0D0D0F),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFD71921),
          secondary: Color(0xFFFFFFFF),
          surface: Color(0xFF18181B),
        ),
        useMaterial3: true,
      ),
      home: const PantallaPrincipal(),
    );
  }
}

class PantallaPrincipal extends StatefulWidget {
  const PantallaPrincipal({super.key});

  @override
  State<PantallaPrincipal> createState() => _PantallaPrincipalState();
}

class _PantallaPrincipalState extends State<PantallaPrincipal> {
  int _indiceActual = 0;
  bool _servidorActivo = false;
  bool _comprobando = true;

  @override
  void initState() {
    super.initState();
    _inicializarApp();
  }

  Future<void> _inicializarApp() async {
    NotificacionesBridge.configurarListeners(
      onAbrirChat: () {
        if (!mounted) return;
        setState(() => _indiceActual = 0);
      },
      onRecargarChat: () {
        ChatStorageHelper.chatUpdateNotifier.value++;
      },
    );

    final abrirInicial = await NotificacionesBridge.consumirAperturaInicial();
    if (abrirInicial && mounted) {
      setState(() => _indiceActual = 0);
    }

    await _verificarConexion();
    if (_servidorActivo) {
      await NotificacionesBridge.sincronizarTodoConAndroid();
    }
  }

  Future<void> _verificarConexion() async {
    setState(() => _comprobando = true);
    final ok = await ApiService.checkHealth();
    if (!mounted) return;
    setState(() {
      _servidorActivo = ok;
      _comprobando = false;
    });
    if (ok) {
      NotificacionesBridge.sincronizarTodoConAndroid();
    }
  }

  Future<void> _ejecutarNotificacionManual(String idNotif) async {
    final notif = await ApiService.ejecutarNotificacionAhora(idNotif);
    if (notif != null && notif is Map && mounted) {
      final textoResumen = (notif['respuesta'] ?? '').toString().trim();
      final tituloNotif = (notif['titulo'] ?? 'Notificación').toString().trim();
      if (textoResumen.isEmpty) return;

      await ChatStorageHelper.agregarMensajeAlHistorial({
        'esUsuario': false,
        'texto': textoResumen,
        'accion': 'notificacion_programada_msg',
        'titulo_accion': tituloNotif,
        'hora': DateFormat('HH:mm').format(DateTime.now()),
      });

      await NotificacionesBridge.mostrarNotificacionSistema(
        tituloNotif,
        textoResumen,
      );

      if (mounted) {
        setState(() => _indiceActual = 0);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<Widget> pantallas = [
      const ChatScreen(),
      const TareasScreen(),
      const CalendarioScreen(),
      const DiarioScreen(),
      NotificacionesScreen(
        onDispararNotificacion: _ejecutarNotificacionManual,
      ),
    ];

    final List<String> titulos = [
      'Asistente Personal',
      'Objetivos y Tareas',
      'Calendario',
      'Mi Diario',
      'Notificaciones',
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D0D0F),
        surfaceTintColor: Colors.transparent,
        title: Row(
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(
                color: Color(0xFFD71921),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                titulos[_indiceActual],
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: InkWell(
              onTap: _verificarConexion,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _comprobando
                      ? const Color(0x339E9E9E)
                      : (_servidorActivo
                          ? const Color(0x2622C55E)
                          : const Color(0x26EF4444)),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _comprobando
                        ? Colors.grey
                        : (_servidorActivo ? Colors.green : Colors.redAccent),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.circle,
                      size: 8,
                      color: _comprobando
                          ? Colors.grey
                          : (_servidorActivo ? Colors.green : Colors.redAccent),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _comprobando
                          ? 'Conectando...'
                          : (_servidorActivo
                              ? 'Nothing Phone'
                              : 'Sin conexión'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: pantallas[_indiceActual],
      bottomNavigationBar: NavigationBar(
        backgroundColor: const Color(0xFF141417),
        indicatorColor: const Color(0x33D71921),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        selectedIndex: _indiceActual,
        onDestinationSelected: (int index) {
          setState(() => _indiceActual = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline, size: 21),
            selectedIcon:
                Icon(Icons.chat_bubble, color: Color(0xFFD71921), size: 21),
            label: 'Chat IA',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_rounded, size: 21),
            selectedIcon: Icon(Icons.bar_chart_rounded,
                color: Color(0xFFD71921), size: 21),
            label: 'Tareas',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined, size: 21),
            selectedIcon: Icon(Icons.calendar_month,
                color: Color(0xFFD71921), size: 21),
            label: 'Agenda',
          ),
          NavigationDestination(
            icon: Icon(Icons.menu_book_outlined, size: 21),
            selectedIcon:
                Icon(Icons.menu_book, color: Color(0xFFD71921), size: 21),
            label: 'Diario',
          ),
          NavigationDestination(
            icon: Icon(Icons.notifications_none_rounded, size: 21),
            selectedIcon: Icon(Icons.notifications_active,
                color: Color(0xFFD71921), size: 21),
            label: 'Avisos',
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// PANTALLA 1: CHAT IA
// ============================================================================
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  final TextEditingController _reglaController = TextEditingController();
  String _categoriaMemoria = 'Estilo';
  bool _mostrarMemoria = false;
  List<dynamic> _reglasMemoria = [];

  List<dynamic> _mensajes = [];
  bool _enviando = false;

  final List<String> _categoriasMemoria = [
    'Estilo',
    'Rutina',
    'Dato_Personal',
    'Proyecto',
  ];

  @override
  void initState() {
    super.initState();
    _cargarHistorialLocal();
    _cargarMemoria();
    ChatStorageHelper.chatUpdateNotifier.addListener(_onExternalChatUpdate);
  }

  @override
  void dispose() {
    ChatStorageHelper.chatUpdateNotifier.removeListener(_onExternalChatUpdate);
    _controller.dispose();
    _inputFocusNode.dispose();
    _scrollController.dispose();
    _reglaController.dispose();
    super.dispose();
  }

  void _onExternalChatUpdate() {
    _cargarHistorialLocal();
  }

  Future<void> _cargarHistorialLocal() async {
    final cargados = await ChatStorageHelper.leerMensajes();
    if (!mounted) return;
    setState(() {
      _mensajes = cargados;
    });
    _bajarScroll();
  }

  Future<void> _limpiarHistorialLocal() async {
    final inicial = [
      {
        'esUsuario': false,
        'texto': 'Historial local limpiado.',
        'accion': '',
        'titulo_accion': '',
        'hora': DateFormat('HH:mm').format(DateTime.now()),
      }
    ];
    setState(() => _mensajes = inicial);
    await ChatStorageHelper.guardarMensajes(inicial);
  }

  Future<void> _cargarMemoria() async {
    final datos = await ApiService.obtenerMemoria();
    if (!mounted) return;
    setState(() => _reglasMemoria = datos);
  }

  Future<void> _agregarReglaMemoria() async {
    final texto = _reglaController.text.trim();
    if (texto.isEmpty) return;
    final ok = await ApiService.crearMemoria(_categoriaMemoria, texto);
    if (!mounted) return;
    if (ok) {
      _reglaController.clear();
      await _cargarMemoria();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFFD71921),
          content: Text(
            'No se pudo guardar la regla. Revisa que api.py esté actualizado en Termux.',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
    }
  }

  Future<void> _toggleReglaMemoria(dynamic item, bool valor) async {
    final id = (item['id'] ?? '').toString();
    setState(() => item['activa'] = valor);
    if (id.isNotEmpty) {
      await ApiService.actualizarMemoria(id, {'activa': valor});
    }
  }

  Future<void> _borrarReglaMemoria(dynamic item) async {
    final id = (item['id'] ?? '').toString();
    if (id.isEmpty) return;
    final ok = await ApiService.eliminarMemoria(id);
    if (ok) {
      await _cargarMemoria();
    }
  }

  void _bajarScroll() {
    Future.delayed(const Duration(milliseconds: 120), () {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _insertarComandoEnInput(String comandoTexto) {
    setState(() {
      _controller.text = comandoTexto;
      _controller.selection = TextSelection.fromPosition(
        TextPosition(offset: _controller.text.length),
      );
    });
    _inputFocusNode.requestFocus();
  }

  Future<void> _enviarMensaje() async {
    final texto = _controller.text.trim();
    if (texto.isEmpty || _enviando) return;

    _controller.clear();
    setState(() {
      _mensajes.add({
        'esUsuario': true,
        'texto': texto,
        'accion': '',
        'titulo_accion': '',
        'hora': DateFormat('HH:mm').format(DateTime.now()),
      });
      _enviando = true;
    });
    await ChatStorageHelper.guardarMensajes(_mensajes);
    _bajarScroll();

    try {
      final res = await ApiService.enviarMensaje(texto);
      if (!mounted) return;
      final String accion = (res['accion'] ?? '').toString();
      final String tituloAccion = (res['titulo_accion'] ?? '').toString();
      setState(() {
        _mensajes.add({
          'esUsuario': false,
          'texto': (res['respuesta'] ?? 'Procesado correctamente.').toString(),
          'accion': accion,
          'titulo_accion': tituloAccion,
          'hora': DateFormat('HH:mm').format(DateTime.now()),
        });
      });
      await ChatStorageHelper.guardarMensajes(_mensajes);

      if (accion == 'tarea_guardada' ||
          accion == 'tarea_periodica_guardada' ||
          accion == 'notificacion_programada') {
        NotificacionesBridge.sincronizarTodoConAndroid();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _mensajes.add({
          'esUsuario': false,
          'texto':
              'No se pudo conectar con el Nothing Phone. Verifica que el servidor esté encendido.',
          'accion': 'error',
          'titulo_accion': '',
          'hora': DateFormat('HH:mm').format(DateTime.now()),
        });
      });
      await ChatStorageHelper.guardarMensajes(_mensajes);
    } finally {
      if (mounted) {
        setState(() => _enviando = false);
        _bajarScroll();
      }
    }
  }

  String _etiquetaAccion(String accion, String tituloPersonalizado) {
    if (tituloPersonalizado.trim().isNotEmpty) {
      return tituloPersonalizado.trim();
    }
    switch (accion) {
      case 'tarea_guardada':
        return 'Tarea registrada en PocketBase';
      case 'tarea_periodica_guardada':
        return 'Tarea periódica programada';
      case 'diario_guardado':
        return 'Guardado en Diario (/recordar)';
      case 'notificacion_programada':
        return 'Notificación programada';
      case 'notificacion_programada_msg':
        return 'Notificación programada';
      case 'aviso_tarea':
        return 'Aviso de tarea (15 min)';
      case 'consulta':
        return 'Consulta de memoria';
      case 'error':
        return 'Error de conexión';
      default:
        return '';
    }
  }

  Color _colorAccion(String accion) {
    switch (accion) {
      case 'tarea_guardada':
      case 'tarea_periodica_guardada':
        return const Color(0xFF22C55E);
      case 'diario_guardado':
        return const Color(0xFFA855F7);
      case 'notificacion_programada':
      case 'notificacion_programada_msg':
      case 'aviso_tarea':
        return const Color(0xFFF59E0B);
      case 'error':
        return Colors.redAccent;
      default:
        return const Color(0xFF38BDF8);
    }
  }

  @override
  Widget build(BuildContext context) {
    final int reglasActivas =
        _reglasMemoria.where((r) => r['activa'] != false).length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () =>
                      setState(() => _mostrarMemoria = !_mostrarMemoria),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF141417),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _mostrarMemoria
                            ? const Color(0xFFD71921)
                            : const Color(0xFF27272A),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'MEMORIA DE PREFERENCIAS IA',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0x26D71921),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFD71921)),
                          ),
                          child: Text(
                            '$reglasActivas REGLAS ${_mostrarMemoria ? "▲" : "▼"}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Limpiar historial de chat',
                onPressed: _limpiarHistorialLocal,
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF141417),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFF27272A)),
                  ),
                ),
                icon: const Icon(Icons.cleaning_services_outlined,
                    size: 19, color: Colors.white70),
              ),
            ],
          ),
        ),
        if (_mostrarMemoria)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            padding: const EdgeInsets.all(12),
            constraints: const BoxConstraints(maxHeight: 230),
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E1E24),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: _categoriaMemoria,
                          dropdownColor: const Color(0xFF1E1E24),
                          style: const TextStyle(
                              fontSize: 12.5, color: Colors.white),
                          items: _categoriasMemoria
                              .map((c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(c),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _categoriaMemoria = v);
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _reglaController,
                        style: const TextStyle(fontSize: 13),
                        decoration: InputDecoration(
                          hintText: 'Ej: Háblame directo...',
                          hintStyle: const TextStyle(
                              color: Colors.white38, fontSize: 12.5),
                          filled: true,
                          fillColor: const Color(0xFF1E1E24),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: _agregarReglaMemoria,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFD71921),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child:
                            const Icon(Icons.add, color: Colors.white, size: 20),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: _reglasMemoria.isEmpty
                      ? const Center(
                          child: Text(
                            'No hay reglas creadas todavía. Escribe una arriba y pulsa +.',
                            style:
                                TextStyle(fontSize: 12, color: Colors.white54),
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: _reglasMemoria.length,
                          itemBuilder: (context, index) {
                            final r = _reglasMemoria[index];
                            final contenido =
                                (r['contenido'] ?? r['regla'] ?? '').toString();
                            final cat = (r['categoria'] ?? 'Estilo').toString();
                            final activa = r['activa'] != false;

                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                children: [
                                  Switch(
                                    value: activa,
                                    activeThumbColor: const Color(0xFF22C55E),
                                    onChanged: (val) =>
                                        _toggleReglaMemoria(r, val),
                                  ),
                                  Expanded(
                                    child: Text(
                                      '[$cat] $contenido',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: activa
                                            ? Colors.white
                                            : Colors.white38,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline,
                                        size: 18, color: Colors.redAccent),
                                    onPressed: () => _borrarReglaMemoria(r),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            itemCount: _mensajes.length,
            itemBuilder: (context, index) {
              final msg = _mensajes[index];
              final bool esUsuario = msg['esUsuario'] == true;
              final String accion = (msg['accion'] ?? '').toString();
              final String tituloCustom =
                  (msg['titulo_accion'] ?? '').toString();
              final String etiqueta = _etiquetaAccion(accion, tituloCustom);
              final Color colAccion = _colorAccion(accion);

              return Align(
                alignment:
                    esUsuario ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.84,
                  ),
                  decoration: BoxDecoration(
                    color: esUsuario
                        ? const Color(0xFFD71921)
                        : const Color(0xFF18181C),
                    borderRadius: BorderRadius.only(
                      topLeft: const Radius.circular(16),
                      topRight: const Radius.circular(16),
                      bottomLeft: Radius.circular(esUsuario ? 16 : 4),
                      bottomRight: Radius.circular(esUsuario ? 4 : 16),
                    ),
                    border: esUsuario
                        ? null
                        : Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!esUsuario && etiqueta.isNotEmpty) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: colAccion.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: colAccion.withValues(alpha: 0.5)),
                          ),
                          child: Text(
                            etiqueta,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: colAccion,
                            ),
                          ),
                        ),
                      ],
                      Text(
                        (msg['texto'] ?? '').toString(),
                        style: const TextStyle(
                          fontSize: 14.5,
                          height: 1.38,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.bottomRight,
                        child: Text(
                          (msg['hora'] ?? '').toString(),
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white60,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (_enviando)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text(
                  'Qwen 2.5 procesando en Nothing Phone...',
                  style: TextStyle(fontSize: 12, color: Colors.white60),
                ),
              ],
            ),
          ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ActionChip(
                  avatar: const Icon(Icons.bookmark_add_outlined,
                      size: 16, color: Color(0xFFA855F7)),
                  label: const Text('/recordar · Guardar en Diario'),
                  backgroundColor: const Color(0xFF18181B),
                  side: const BorderSide(color: Color(0xFF2E2E36)),
                  labelStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white),
                  onPressed: () => _insertarComandoEnInput('/recordar '),
                ),
                const SizedBox(width: 8),
                ActionChip(
                  avatar: const Icon(Icons.notifications_active_outlined,
                      size: 16, color: Color(0xFFF59E0B)),
                  label: const Text('/notificacion · Programar aviso'),
                  backgroundColor: const Color(0xFF18181B),
                  side: const BorderSide(color: Color(0xFF2E2E36)),
                  labelStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white),
                  onPressed: () => _insertarComandoEnInput('/notificacion '),
                ),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
          color: const Color(0xFF141417),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _inputFocusNode,
                  keyboardType: TextInputType.text,
                  textCapitalization: TextCapitalization.sentences,
                  autocorrect: true,
                  enableSuggestions: true,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _enviarMensaje(),
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    hintText:
                        'Tarea, tarea periódica, /recordar o /notificacion...',
                    hintStyle:
                        const TextStyle(color: Colors.white38, fontSize: 13.5),
                    filled: true,
                    fillColor: const Color(0xFF222227),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CircleAvatar(
                backgroundColor: const Color(0xFFD71921),
                radius: 23,
                child: IconButton(
                  icon: const Icon(Icons.send_rounded, color: Colors.white),
                  onPressed: _enviando ? null : _enviarMensaje,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// PANTALLA 2: OBJETIVOS Y TAREAS (NO REALIZADAS + POP-UP DESHACER + PERIÓDICAS)
// ============================================================================
class TareasScreen extends StatefulWidget {
  const TareasScreen({super.key});

  @override
  State<TareasScreen> createState() => _TareasScreenState();
}

class _TareasScreenState extends State<TareasScreen> {
  List<dynamic> _tareas = [];
  List<dynamic> _periodicas = [];
  bool _cargando = true;
  bool _mostrarDashboard = false;
  bool _mostrarPeriodicas = false;
  int _resetSwipeCounter = 0;

  final String _periodoSeleccionado = 'Histórico';
  String _etiquetaSeleccionada = 'Todas';
  String _estadoFiltro = 'Todas';

  final List<String> _etiquetasBase = [
    'Gimnasio',
    'Trabajo',
    'Estudio',
    'Personal',
  ];

  final List<String> _letrasDias = ['L', 'M', 'X', 'J', 'V', 'S', 'D'];

  @override
  void initState() {
    super.initState();
    _cargarTareas();
  }

  Future<void> _cargarTareas() async {
    setState(() => _cargando = true);
    final datos = await ApiService.obtenerTareas();
    final per = await ApiService.obtenerTareasPeriodicas();
    if (!mounted) return;
    setState(() {
      _tareas = datos;
      _periodicas = per;
      _cargando = false;
    });
    NotificacionesBridge.sincronizarTodoConAndroid();
  }

  String _obtenerEtiqueta(dynamic t) {
    final explicita =
        (t['etiqueta'] ?? t['categoria'] ?? '').toString().trim();
    if (_etiquetasBase.contains(explicita)) return explicita;
    return 'Personal';
  }

  bool _estaCompletada(dynamic t) {
    final est = (t['estado'] ?? '').toString().toLowerCase().trim();
    return est == 'completada' || est == 'completado' || est == 'hecha';
  }

  bool _estaNoRealizada(dynamic t) {
    final est = (t['estado'] ?? '').toString().toLowerCase().trim();
    return est == 'no_realizada';
  }

  DateTime? _parsearFechaLimite(dynamic t) {
    final rawLimite = (t['fecha_limite'] ?? '').toString().trim();
    if (rawLimite.isEmpty || rawLimite == 'No especificada') return null;

    final iso = DateTime.tryParse(rawLimite);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);

    final partes = rawLimite.split(RegExp(r'[/\-]'));
    if (partes.length == 3) {
      final p0 = int.tryParse(partes[0]);
      final p1 = int.tryParse(partes[1]);
      final p2 = int.tryParse(partes[2]);
      if (p0 != null && p1 != null && p2 != null) {
        if (p0 > 1900) return DateTime(p0, p1, p2);
        if (p2 > 1900) return DateTime(p2, p1, p0);
      }
    }
    return null;
  }

  DateTime _obtenerFechaParaOrden(dynamic t) {
    final f = _parsearFechaLimite(t);
    if (f != null) return f;
    final rawCreated = (t['created'] ?? '').toString().trim();
    final created = DateTime.tryParse(rawCreated);
    if (created != null) return created.toLocal();
    return DateTime.now();
  }

  DateTime _obtenerFechaActualizacion(dynamic t) {
    final rawUpd = (t['updated'] ?? t['created'] ?? '').toString().trim();
    final parsed = DateTime.tryParse(rawUpd);
    if (parsed != null) return parsed.toLocal();
    return DateTime(2000);
  }

  bool _esTareaVencida(dynamic t) {
    if (_estaCompletada(t) || _estaNoRealizada(t)) return false;
    final f = _parsearFechaLimite(t);
    if (f == null) return false;
    final ahora = DateTime.now();
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    return f.isBefore(hoy);
  }

  String _formatearFechaHumana(dynamic t) {
    final f = _parsearFechaLimite(t);
    if (f != null) {
      return DateFormat('dd/MM/yyyy').format(f);
    }
    return (t['fecha_limite'] ?? '').toString();
  }

  // Oculta las marcadas como "no_realizada" del feed principal
  List<dynamic> _todasLasTareasFiltradas({String? forzarEtiqueta}) {
    final etqFiltro = forzarEtiqueta ?? _etiquetaSeleccionada;
    final lista = _tareas.where((t) {
      if (_estaNoRealizada(t)) return false;
      return etqFiltro == 'Todas' || _obtenerEtiqueta(t) == etqFiltro;
    }).toList();

    lista.sort((a, b) {
      final compA = _estaCompletada(a);
      final compB = _estaCompletada(b);
      if (compA != compB) return compA ? 1 : -1;

      if (compA && compB) {
        final updA = _obtenerFechaActualizacion(a);
        final updB = _obtenerFechaActualizacion(b);
        return updB.compareTo(updA);
      }

      final fA = _obtenerFechaParaOrden(a);
      final fB = _obtenerFechaParaOrden(b);
      return fA.compareTo(fB);
    });
    return lista;
  }

  Future<void> _alternarEstadoTarea(dynamic tarea) async {
    final bool actual = _estaCompletada(tarea);
    final String nuevoEstado = actual ? 'pendiente' : 'completada';
    final String id = (tarea['id'] ?? '').toString();
    final String prevUpdated = (tarea['updated'] ?? '').toString();

    setState(() {
      tarea['estado'] = nuevoEstado;
      tarea['updated'] = DateTime.now().toUtc().toIso8601String();
    });

    if (id.isNotEmpty) {
      final ok = await ApiService.actualizarEstadoTarea(
        id,
        nuevoEstado,
        etiqueta: _obtenerEtiqueta(tarea),
      );
      if (ok) {
        NotificacionesBridge.sincronizarTodoConAndroid();
      } else if (mounted) {
        setState(() {
          tarea['estado'] = actual ? 'completada' : 'pendiente';
          tarea['updated'] = prevUpdated;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFFD71921),
            content: Text(
              'Error al actualizar en PocketBase. Verifica API Rules (Update) en tareas.',
              style: TextStyle(color: Colors.white),
            ),
          ),
        );
      }
    }
  }

  Future<void> _marcarNoRealizada(dynamic tarea) async {
    final String id = (tarea['id'] ?? '').toString();
    final String estadoPrevio = (tarea['estado'] ?? 'pendiente').toString();
    final String titulo = (tarea['titulo'] ?? 'Tarea').toString();

    setState(() {
      tarea['estado'] = 'no_realizada';
    });

    if (id.isNotEmpty) {
      final ok = await ApiService.actualizarEstadoTarea(
        id,
        'no_realizada',
        etiqueta: _obtenerEtiqueta(tarea),
      );
      if (ok) {
        NotificacionesBridge.sincronizarTodoConAndroid();
        if (!mounted) return;
        ScaffoldMessenger.of(context).clearSnackBars();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF27272A),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            content: Text(
              'Marcada como no realizada: "$titulo"',
              style: const TextStyle(color: Colors.white),
            ),
            action: SnackBarAction(
              label: 'DESHACER',
              textColor: const Color(0xFFD71921),
              onPressed: () async {
                setState(() => tarea['estado'] = estadoPrevio);
                await ApiService.actualizarEstadoTarea(id, estadoPrevio);
                NotificacionesBridge.sincronizarTodoConAndroid();
              },
            ),
          ),
        );
      } else if (mounted) {
        setState(() => tarea['estado'] = estadoPrevio);
      }
    }
  }

  Future<void> _eliminarConPopUpDeshacer(dynamic tarea, String id) async {
    final Map copiaTarea = Map.from(tarea as Map);
    final String titulo = (copiaTarea['titulo'] ?? 'Tarea').toString();

    final ok = await ApiService.eliminarTarea(id);
    if (!mounted) return;

    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFFD71921),
          content: Text(
            'No se pudo eliminar en PocketBase. Verifica API Rules (Delete).',
            style: TextStyle(color: Colors.white),
          ),
        ),
      );
      await _cargarTareas();
      return;
    }

    NotificacionesBridge.sincronizarTodoConAndroid();

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1F1F24),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFD71921), width: 1),
        ),
        duration: const Duration(seconds: 6),
        content: Row(
          children: [
            const Icon(Icons.delete_sweep_outlined,
                color: Color(0xFFD71921), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Tarea "$titulo" eliminada',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'DESHACER',
          textColor: const Color(0xFF22C55E),
          onPressed: () async {
            final restaurada = await ApiService.crearTarea({
              'titulo': copiaTarea['titulo'],
              'estado': copiaTarea['estado'] ?? 'pendiente',
              'prioridad': copiaTarea['prioridad'] ?? 'media',
              'etiqueta': _obtenerEtiqueta(copiaTarea),
              'fecha_limite': copiaTarea['fecha_limite'] ?? '',
              'hora': copiaTarea['hora'] ?? 'No especificada',
              'ubicacion': copiaTarea['ubicacion'] ?? 'No especificada',
            });
            if (restaurada) {
              await _cargarTareas();
            }
          },
        ),
      ),
    );
  }

  Future<void> _mostrarDialogoEditarTarea(dynamic tarea) async {
    final tituloCtrl =
        TextEditingController(text: (tarea['titulo'] ?? '').toString());
    final horaCtrl = TextEditingController(
        text: (tarea['hora'] ?? 'No especificada').toString());
    final ubicacionCtrl = TextEditingController(
        text: (tarea['ubicacion'] ?? 'No especificada').toString());

    DateTime fechaSeleccionada =
        _parsearFechaLimite(tarea) ?? DateTime.now();
    String etiquetaSel = _obtenerEtiqueta(tarea);
    String prioridadSel =
        (tarea['prioridad'] ?? 'media').toString().toLowerCase();
    if (!['alta', 'media', 'baja'].contains(prioridadSel)) {
      prioridadSel = 'media';
    }

    final guardado = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: const Color(0xFF18181B),
              title: const Text('Editar tarea',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: tituloCtrl,
                      decoration: const InputDecoration(labelText: 'Título'),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: etiquetaSel,
                            dropdownColor: const Color(0xFF18181B),
                            decoration:
                                const InputDecoration(labelText: 'Etiqueta'),
                            items: _etiquetasBase
                                .map((e) =>
                                    DropdownMenuItem(value: e, child: Text(e)))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setStateDialog(() => etiquetaSel = v);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: prioridadSel,
                            dropdownColor: const Color(0xFF18181B),
                            decoration:
                                const InputDecoration(labelText: 'Prioridad'),
                            items: ['alta', 'media', 'baja']
                                .map((p) => DropdownMenuItem(
                                    value: p, child: Text(p.toUpperCase())))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setStateDialog(() => prioridadSel = v);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: fechaSeleccionada,
                          firstDate: DateTime(2020),
                          lastDate: DateTime(2035),
                        );
                        if (picked != null) {
                          setStateDialog(() => fechaSeleccionada = picked);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF222227),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.calendar_today,
                                size: 16, color: Colors.white70),
                            const SizedBox(width: 10),
                            Text(
                              'Fecha: ${DateFormat('dd/MM/yyyy').format(fechaSeleccionada)}',
                              style: const TextStyle(fontSize: 13.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: horaCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Hora (HH:MM · aviso 15 min antes)'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: ubicacionCtrl,
                      decoration:
                          const InputDecoration(labelText: 'Ubicación'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFD71921)),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Guardar',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );

    if (guardado == true) {
      final String id = (tarea['id'] ?? '').toString();
      final String fechaIso =
          DateFormat('yyyy-MM-dd').format(fechaSeleccionada);
      final Map cambios = {
        'titulo': tituloCtrl.text.trim(),
        'etiqueta': etiquetaSel,
        'prioridad': prioridadSel,
        'fecha_limite': fechaIso,
        'hora': horaCtrl.text.trim(),
        'ubicacion': ubicacionCtrl.text.trim(),
      };

      final ok = await ApiService.actualizarTarea(id, cambios);
      if (!mounted) return;
      if (ok) {
        setState(() {
          tarea.addAll(cambios);
          _resetSwipeCounter++;
        });
        NotificacionesBridge.sincronizarTodoConAndroid();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFFD71921),
            content: Text(
              'Error al actualizar en PocketBase. Verifica API Rules (Update) en tareas.',
              style: TextStyle(color: Colors.white),
            ),
          ),
        );
      }
    } else if (mounted) {
      setState(() => _resetSwipeCounter++);
    }
  }

  Future<void> _mostrarDialogoTareaPeriodica({dynamic existente}) async {
    final bool esEdicion = existente != null;
    final tituloCtrl = TextEditingController(
      text: esEdicion ? (existente['titulo'] ?? '').toString() : '',
    );
    final horaCtrl = TextEditingController(
      text: esEdicion
          ? (existente['hora'] ?? 'No especificada').toString()
          : '09:00',
    );
    final ubicacionCtrl = TextEditingController(
      text: esEdicion
          ? (existente['ubicacion'] ?? 'No especificada').toString()
          : 'No especificada',
    );

    String frecuenciaSel = esEdicion
        ? (existente['frecuencia'] ?? 'semanal').toString().toLowerCase()
        : 'semanal';
    if (!['diaria', 'semanal', 'mensual'].contains(frecuenciaSel)) {
      frecuenciaSel = 'semanal';
    }

    final List<int> diasSel = [];
    if (esEdicion && existente['dias_semana'] is List) {
      for (final d in existente['dias_semana']) {
        final v = int.tryParse(d.toString());
        if (v != null && v >= 0 && v <= 6) diasSel.add(v);
      }
    } else if (!esEdicion) {
      diasSel.addAll([0, 2, 4]);
    }

    int diaMesSel = esEdicion
        ? (int.tryParse((existente['dia_mes'] ?? 1).toString()) ?? 1)
        : DateTime.now().day;

    String etiquetaSel =
        esEdicion ? _obtenerEtiqueta(existente) : 'Personal';
    String prioridadSel = esEdicion
        ? (existente['prioridad'] ?? 'media').toString().toLowerCase()
        : 'media';
    if (!['alta', 'media', 'baja'].contains(prioridadSel)) {
      prioridadSel = 'media';
    }

    final guardado = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: const Color(0xFF18181B),
              title: Text(
                esEdicion ? 'Editar tarea periódica' : 'Nueva tarea periódica',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: tituloCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Título de la tarea',
                        hintText: 'Ej: Entrenar pierna',
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('Periodicidad:',
                        style: TextStyle(fontSize: 12, color: Colors.white70)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: ['diaria', 'semanal', 'mensual'].map((f) {
                        final sel = frecuenciaSel == f;
                        return ChoiceChip(
                          label: Text(
                            f[0].toUpperCase() + f.substring(1),
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: sel,
                          selectedColor: const Color(0x44D71921),
                          onSelected: (_) {
                            setStateDialog(() => frecuenciaSel = f);
                          },
                        );
                      }).toList(),
                    ),
                    if (frecuenciaSel == 'semanal') ...[
                      const SizedBox(height: 10),
                      const Text('Días de la semana:',
                          style:
                              TextStyle(fontSize: 12, color: Colors.white70)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: List.generate(7, (idx) {
                          final sel = diasSel.contains(idx);
                          return FilterChip(
                            label: Text(_letrasDias[idx],
                                style: const TextStyle(fontSize: 12)),
                            selected: sel,
                            selectedColor: const Color(0xFFD71921),
                            onSelected: (v) {
                              setStateDialog(() {
                                if (v) {
                                  if (!diasSel.contains(idx)) diasSel.add(idx);
                                } else {
                                  diasSel.remove(idx);
                                }
                              });
                            },
                          );
                        }),
                      ),
                    ],
                    if (frecuenciaSel == 'mensual') ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<int>(
                        initialValue: diaMesSel.clamp(1, 31),
                        dropdownColor: const Color(0xFF18181B),
                        decoration:
                            const InputDecoration(labelText: 'Día del mes'),
                        items: List.generate(31, (i) => i + 1)
                            .map((d) => DropdownMenuItem<int>(
                                  value: d,
                                  child: Text('Día $d de cada mes'),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setStateDialog(() => diaMesSel = v);
                        },
                      ),
                    ],
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: etiquetaSel,
                            dropdownColor: const Color(0xFF18181B),
                            decoration:
                                const InputDecoration(labelText: 'Etiqueta'),
                            items: _etiquetasBase
                                .map((e) =>
                                    DropdownMenuItem(value: e, child: Text(e)))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setStateDialog(() => etiquetaSel = v);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: prioridadSel,
                            dropdownColor: const Color(0xFF18181B),
                            decoration:
                                const InputDecoration(labelText: 'Prioridad'),
                            items: ['alta', 'media', 'baja']
                                .map((p) => DropdownMenuItem(
                                    value: p, child: Text(p.toUpperCase())))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setStateDialog(() => prioridadSel = v);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    InkWell(
                      onTap: () async {
                        final partes = horaCtrl.text.split(':');
                        final hIni = int.tryParse(partes.first) ?? 9;
                        final mIni = partes.length > 1
                            ? (int.tryParse(partes[1]) ?? 0)
                            : 0;
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: TimeOfDay(hour: hIni, minute: mIni),
                        );
                        if (picked != null) {
                          final hh = picked.hour.toString().padLeft(2, '0');
                          final mm = picked.minute.toString().padLeft(2, '0');
                          setStateDialog(() => horaCtrl.text = '$hh:$mm');
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF222227),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.access_time,
                                size: 16, color: Color(0xFFF59E0B)),
                            const SizedBox(width: 8),
                            Text('Hora: ${horaCtrl.text}',
                                style: const TextStyle(fontSize: 13.5)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: ubicacionCtrl,
                      decoration:
                          const InputDecoration(labelText: 'Ubicación'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFD71921)),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Guardar',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );

    if (guardado == true && tituloCtrl.text.trim().isNotEmpty) {
      final Map datos = {
        'titulo': tituloCtrl.text.trim(),
        'frecuencia': frecuenciaSel,
        'dias_semana': diasSel.isEmpty ? [0] : (diasSel..sort()),
        'dia_mes': diaMesSel,
        'hora': horaCtrl.text.trim(),
        'etiqueta': etiquetaSel,
        'prioridad': prioridadSel,
        'ubicacion': ubicacionCtrl.text.trim(),
        'activa': true,
      };
      if (esEdicion) {
        final id = (existente['id'] ?? '').toString();
        await ApiService.actualizarTareaPeriodica(id, datos);
      } else {
        await ApiService.crearTareaPeriodica(datos);
      }
      await _cargarTareas();
    }
  }

  String _resumenFrecuencia(dynamic p) {
    final frec = (p['frecuencia'] ?? 'semanal').toString().toLowerCase();
    if (frec == 'diaria') return 'Todos los días';
    if (frec == 'mensual') return 'Día ${p['dia_mes'] ?? 1} de cada mes';
    final List<String> letras = [];
    if (p['dias_semana'] is List) {
      for (final d in p['dias_semana']) {
        final idx = int.tryParse(d.toString());
        if (idx != null && idx >= 0 && idx < 7) letras.add(_letrasDias[idx]);
      }
    }
    return 'Semanal (${letras.isEmpty ? "L" : letras.join(", ")})';
  }

  Color _colorEtiqueta(String etiqueta) {
    switch (etiqueta.toLowerCase()) {
      case 'gimnasio':
        return const Color(0xFF22C55E);
      case 'trabajo':
        return const Color(0xFF38BDF8);
      case 'estudio':
        return const Color(0xFFA855F7);
      case 'personal':
        return const Color(0xFFF59E0B);
      default:
        return const Color(0xFFD71921);
    }
  }

  Color _colorPrioridad(String prioridad) {
    switch (prioridad.toLowerCase()) {
      case 'alta':
        return Colors.redAccent;
      case 'media':
        return Colors.orangeAccent;
      case 'baja':
        return Colors.greenAccent;
      default:
        return Colors.blueGrey;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    final todasFiltradas = _todasLasTareasFiltradas();
    final int totalTareas = todasFiltradas.length;
    final int completadas =
        todasFiltradas.where((t) => _estaCompletada(t)).length;
    final int porcentajeGlobal =
        totalTareas > 0 ? ((completadas / totalTareas) * 100).round() : 0;

    final tareasLista = todasFiltradas.where((t) {
      if (_estadoFiltro == 'Pendientes') return !_estaCompletada(t);
      if (_estadoFiltro == 'Hechas') return _estaCompletada(t);
      return true;
    }).toList();

    return RefreshIndicator(
      onRefresh: _cargarTareas,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          InkWell(
            onTap: () =>
                setState(() => _mostrarDashboard = !_mostrarDashboard),
            borderRadius: BorderRadius.circular(18),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF231518), Color(0xFF141418)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFF382327)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CUMPLIMIENTO · ${_periodoSeleccionado.toUpperCase()} (${_etiquetaSeleccionada.toUpperCase()})',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.7,
                                color: Colors.white54,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  '$porcentajeGlobal%',
                                  style: const TextStyle(
                                    fontSize: 38,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    '$completadas de $totalTareas completadas',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      SizedBox(
                        width: 56,
                        height: 56,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            CircularProgressIndicator(
                              value: totalTareas > 0
                                  ? completadas / totalTareas
                                  : 0.0,
                              strokeWidth: 6,
                              backgroundColor: const Color(0xFF27272A),
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                Color(0xFFD71921),
                              ),
                            ),
                            const Center(
                              child: Icon(Icons.bolt_rounded,
                                  color: Colors.amber, size: 26),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    porcentajeGlobal >= 70
                        ? 'Gran ritmo. Mantén la constancia para cerrar todas tus tareas.'
                        : 'Vas al $porcentajeGlobal%. Elige la tarea más rápida de la lista y márcala ahora para ganar inercia 🚀',
                    style: const TextStyle(
                        fontSize: 13, color: Colors.white70, height: 1.35),
                  ),
                  const Divider(height: 24, color: Color(0xFF2E2326)),
                  Row(
                    children: [
                      const Icon(Icons.bar_chart_rounded,
                          size: 16, color: Colors.amber),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'TOCA PARA VER ESTADÍSTICAS Y OBJETIVOS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.7,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                      Text(
                        _mostrarDashboard ? '▲' : '▼',
                        style: const TextStyle(color: Color(0xFFD71921)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_mostrarDashboard) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF18181B),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'DESGLOSE POR ETIQUETA (TOCA PARA FILTRAR)',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Colors.white54,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ..._etiquetasBase.map((etq) {
                    final l = _todasLasTareasFiltradas(forzarEtiqueta: etq);
                    final tot = l.length;
                    final comp = l.where((t) => _estaCompletada(t)).length;
                    final ratio = tot > 0 ? comp / tot : 0.0;
                    final pct = (ratio * 100).round();
                    final col = _colorEtiqueta(etq);
                    final activa = _etiquetaSeleccionada == etq;

                    return InkWell(
                      onTap: () => setState(() =>
                          _etiquetaSeleccionada = activa ? 'Todas' : etq),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                      color: col, shape: BoxShape.circle),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  etq,
                                  style: TextStyle(
                                    fontWeight: activa
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                  ),
                                ),
                                const Spacer(),
                                Text('$pct% ($comp/$tot)',
                                    style: const TextStyle(
                                        fontSize: 12, color: Colors.white70)),
                              ],
                            ),
                            const SizedBox(height: 5),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: ratio,
                                minHeight: 6,
                                backgroundColor: const Color(0xFF27272A),
                                valueColor: AlwaysStoppedAnimation<Color>(col),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],

          const SizedBox(height: 12),

          // DESPLEGABLE DE TAREAS PERIÓDICAS
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _mostrarPeriodicas
                    ? const Color(0xFFD71921)
                    : const Color(0xFF27272A),
              ),
            ),
            child: Column(
              children: [
                InkWell(
                  onTap: () =>
                      setState(() => _mostrarPeriodicas = !_mostrarPeriodicas),
                  child: Row(
                    children: [
                      const Icon(Icons.repeat_rounded,
                          size: 17, color: Color(0xFF38BDF8)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'TAREAS PERIÓDICAS (${_periodicas.length})',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.7,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _mostrarDialogoTareaPeriodica(),
                        icon: const Icon(Icons.add,
                            size: 16, color: Color(0xFFD71921)),
                        label: const Text('Nueva',
                            style: TextStyle(
                                fontSize: 12, color: Color(0xFFD71921))),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _mostrarPeriodicas ? '▲' : '▼',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.white54),
                      ),
                    ],
                  ),
                ),
                if (_mostrarPeriodicas) ...[
                  const Divider(height: 18, color: Color(0xFF27272A)),
                  if (_periodicas.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'Sin tareas periódicas aún. Pulsa "+ Nueva" o pídelo en el chat.',
                        style: TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                    )
                  else
                    ..._periodicas.map((p) {
                      final id = (p['id'] ?? '').toString();
                      final titulo = (p['titulo'] ?? '').toString();
                      final hora = (p['hora'] ?? '').toString();
                      final activa = p['activa'] != false;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Switch(
                              value: activa,
                              activeThumbColor: const Color(0xFF22C55E),
                              onChanged: (v) async {
                                setState(() => p['activa'] = v);
                                await ApiService.actualizarTareaPeriodica(
                                    id, {'activa': v});
                                await _cargarTareas();
                              },
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: () => _mostrarDialogoTareaPeriodica(
                                    existente: p),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      titulo,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: activa
                                            ? Colors.white
                                            : Colors.white38,
                                      ),
                                    ),
                                    Text(
                                      '${_resumenFrecuencia(p)} · $hora',
                                      style: const TextStyle(
                                          fontSize: 11.5,
                                          color: Colors.white54),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.edit_outlined,
                                  size: 17, color: Colors.white60),
                              onPressed: () =>
                                  _mostrarDialogoTareaPeriodica(existente: p),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline,
                                  size: 17, color: Colors.redAccent),
                              onPressed: () async {
                                await ApiService.eliminarTareaPeriodica(id);
                                await _cargarTareas();
                              },
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ],
            ),
          ),

          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  'MIS TAREAS (${_etiquetaSeleccionada.toUpperCase()})',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: Colors.white70,
                  ),
                ),
              ),
              ...['Todas', 'Pendientes', 'Hechas'].map((est) {
                final sel = _estadoFiltro == est;
                return Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: GestureDetector(
                    onTap: () => setState(() => _estadoFiltro = est),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: sel ? Colors.white : const Color(0xFF18181B),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Text(
                        est,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: sel ? Colors.black : Colors.white70,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '↔ Desliza a la derecha para EDITAR · a la izquierda para ELIMINAR',
            style: TextStyle(fontSize: 11, color: Colors.white38),
          ),
          const SizedBox(height: 10),
          if (tareasLista.isEmpty)
            Container(
              padding: const EdgeInsets.all(32),
              decoration: BoxDecoration(
                color: const Color(0xFF18181B),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: const Center(
                child: Text(
                  'No hay tareas en esta vista.',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
            )
          else
            ...tareasLista.map((t) {
              final String id = (t['id'] ?? '').toString();
              final String titulo = (t['titulo'] ?? 'Sin título').toString();
              final bool completada = _estaCompletada(t);
              final bool vencida = _esTareaVencida(t);
              final String prioridad = (t['prioridad'] ?? 'media').toString();
              final String fechaHumana = _formatearFechaHumana(t);
              final String hora = (t['hora'] ?? '').toString();
              final String etiqueta = _obtenerEtiqueta(t);
              final Color colorEtq = _colorEtiqueta(etiqueta);

              return Dismissible(
                key: ValueKey('${id}_$_resetSwipeCounter'),
                background: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.centerLeft,
                  child: const Row(
                    children: [
                      Icon(Icons.edit, color: Colors.white),
                      SizedBox(width: 8),
                      Text('EDITAR',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                    ],
                  ),
                ),
                secondaryBackground: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD71921),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.centerRight,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text('ELIMINAR',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                      SizedBox(width: 8),
                      Icon(Icons.delete_outline, color: Colors.white),
                    ],
                  ),
                ),
                confirmDismiss: (direction) async {
                  if (direction == DismissDirection.startToEnd) {
                    Future.microtask(() => _mostrarDialogoEditarTarea(t));
                    return false;
                  } else {
                    return true;
                  }
                },
                onDismissed: (_) {
                  setState(
                      () => _tareas.removeWhere((item) => item['id'] == id));
                  _eliminarConPopUpDeshacer(t, id);
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF18181B),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: completada
                          ? const Color(0x4422C55E)
                          : (vencida
                              ? const Color(0x88EF4444)
                              : const Color(0xFF27272A)),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: () => _alternarEstadoTarea(t),
                        child: Container(
                          margin: const EdgeInsets.only(top: 2, right: 12),
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: completada
                                ? const Color(0xFF22C55E)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: completada
                                  ? const Color(0xFF22C55E)
                                  : Colors.white38,
                              width: 2,
                            ),
                          ),
                          child: completada
                              ? const Icon(Icons.check,
                                  size: 16, color: Colors.black)
                              : null,
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: colorEtq.withValues(alpha: 0.18),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                        color: colorEtq.withValues(alpha: 0.5)),
                                  ),
                                  child: Text(
                                    etiqueta.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      color: colorEtq,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0x1FFFFFFF),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    prioridad.toUpperCase(),
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: _colorPrioridad(prioridad),
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  completada
                                      ? 'HECHA'
                                      : (vencida ? 'VENCIDA' : 'PENDIENTE'),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: completada
                                        ? const Color(0xFF22C55E)
                                        : (vencida
                                            ? Colors.redAccent
                                            : Colors.white54),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              titulo,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                decoration: completada
                                    ? TextDecoration.lineThrough
                                    : TextDecoration.none,
                                color:
                                    completada ? Colors.white54 : Colors.white,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                if (fechaHumana.isNotEmpty)
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: vencida
                                            ? const Color(0x26EF4444)
                                            : const Color(0xFF222227),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.event,
                                            size: 13,
                                            color: Colors.redAccent,
                                          ),
                                          const SizedBox(width: 5),
                                          Flexible(
                                            child: Text(
                                              '${vencida ? "Vencida" : "Vence"}: $fechaHumana${hora.isNotEmpty && hora != "No especificada" ? " · 🕒 $hora" : ""}',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: vencida
                                                    ? Colors.redAccent
                                                    : Colors.white70,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                else
                                  const Spacer(),
                                const SizedBox(width: 8),
                                InkWell(
                                  onTap: () => _marcarNoRealizada(t),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0x1AEF4444),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                          color: const Color(0x55EF4444)),
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.block_rounded,
                                            size: 13, color: Colors.redAccent),
                                        SizedBox(width: 4),
                                        Text(
                                          'No realizada',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.redAccent,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

// ============================================================================
// PANTALLA 3: VISTA DE CALENDARIO INSPIRADA EN APP UMH (AGENDA)
// ============================================================================
class CalendarioScreen extends StatefulWidget {
  const CalendarioScreen({super.key});

  @override
  State<CalendarioScreen> createState() => _CalendarioScreenState();
}

class _CalendarioScreenState extends State<CalendarioScreen> {
  List<dynamic> _tareas = [];
  bool _cargando = true;
  late DateTime _mesVisible;
  late DateTime _diaSeleccionado;

  final List<String> _nombresMeses = [
    'ENE',
    'FEB',
    'MAR',
    'ABR',
    'MAY',
    'JUN',
    'JUL',
    'AGO',
    'SEP',
    'OCT',
    'NOV',
    'DIC'
  ];

  final List<String> _diasCabecera = [
    'Lun',
    'Mar',
    'Mié',
    'Jue',
    'Vie',
    'Sáb',
    'Dom'
  ];

  @override
  void initState() {
    super.initState();
    final ahora = DateTime.now();
    _diaSeleccionado = DateTime(ahora.year, ahora.month, ahora.day);
    _mesVisible = DateTime(ahora.year, ahora.month, 1);
    _cargarTareas();
  }

  Future<void> _cargarTareas() async {
    setState(() => _cargando = true);
    final datos = await ApiService.obtenerTareas();
    if (!mounted) return;
    setState(() {
      _tareas = datos;
      _cargando = false;
    });
  }

  DateTime? _parsearFecha(dynamic t) {
    final raw = (t['fecha_limite'] ?? '').toString().trim();
    if (raw.isEmpty || raw == 'No especificada') return null;
    final iso = DateTime.tryParse(raw);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);

    final partes = raw.split(RegExp(r'[/\-]'));
    if (partes.length == 3) {
      final p0 = int.tryParse(partes[0]);
      final p1 = int.tryParse(partes[1]);
      final p2 = int.tryParse(partes[2]);
      if (p0 != null && p1 != null && p2 != null) {
        if (p0 > 1900) return DateTime(p0, p1, p2);
        if (p2 > 1900) return DateTime(p2, p1, p0);
      }
    }
    return null;
  }

  List<dynamic> _tareasDeFecha(DateTime fecha) {
    return _tareas.where((t) {
      final f = _parsearFecha(t);
      if (f == null) return false;
      return f.year == fecha.year &&
          f.month == fecha.month &&
          f.day == fecha.day;
    }).toList();
  }

  String _estadoTarea(dynamic t) {
    final est = (t['estado'] ?? '').toString().toLowerCase().trim();
    if (est == 'completada' || est == 'completado' || est == 'hecha') {
      return 'completada';
    }
    if (est == 'no_realizada') {
      return 'no_realizada';
    }
    return 'pendiente';
  }

  Future<void> _cambiarEstadoDesdeCalendario(
      dynamic t, String nuevoEstado) async {
    final String id = (t['id'] ?? '').toString();
    final String previo = (t['estado'] ?? 'pendiente').toString();
    setState(() => t['estado'] = nuevoEstado);
    if (id.isNotEmpty) {
      final ok = await ApiService.actualizarEstadoTarea(id, nuevoEstado);
      if (ok) {
        NotificacionesBridge.sincronizarTodoConAndroid();
      } else if (mounted) {
        setState(() => t['estado'] = previo);
      }
    }
  }

  void _irAHoy() {
    final ahora = DateTime.now();
    setState(() {
      _diaSeleccionado = DateTime(ahora.year, ahora.month, ahora.day);
      _mesVisible = DateTime(ahora.year, ahora.month, 1);
    });
  }

  void _cambiarDia(int delta) {
    final nuevo = _diaSeleccionado.add(Duration(days: delta));
    setState(() {
      _diaSeleccionado = nuevo;
      _mesVisible = DateTime(nuevo.year, nuevo.month, 1);
    });
  }

  void _cambiarMes(int delta) {
    setState(() {
      _mesVisible = DateTime(_mesVisible.year, _mesVisible.month + delta, 1);
    });
  }

  List<DateTime> _generarCeldasMes(DateTime mes) {
    final primerDia = DateTime(mes.year, mes.month, 1);
    final offsetLunes = primerDia.weekday - 1;
    final inicioGrid = primerDia.subtract(Duration(days: offsetLunes));
    return List.generate(35, (i) => inicioGrid.add(Duration(days: i)));
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    final ahora = DateTime.now();
    final hoy = DateTime(ahora.year, ahora.month, ahora.day);
    final celdas = _generarCeldasMes(_mesVisible);
    final tareasDia = _tareasDeFecha(_diaSeleccionado);

    final pendientesDia =
        tareasDia.where((t) => _estadoTarea(t) == 'pendiente').toList();
    final realizadasDia =
        tareasDia.where((t) => _estadoTarea(t) == 'completada').toList();
    final noRealizadasDia =
        tareasDia.where((t) => _estadoTarea(t) == 'no_realizada').toList();

    final String tituloFecha =
        DateFormat('dd-MM-yyyy').format(_diaSeleccionado);
    final String mesTitulo =
        '${_nombresMeses[_mesVisible.month - 1]} ${_mesVisible.year}';

    return RefreshIndicator(
      onRefresh: _cargarTareas,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // BARRA SUPERIOR ESTILO UMH (FECHA ACTUAL SELECCIONADA + BOTÓN HOY)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF18181B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Row(
              children: [
                const Icon(Icons.event_note_rounded,
                    color: Color(0xFFD71921), size: 20),
                const SizedBox(width: 10),
                Text(
                  tituloFecha,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: Colors.white,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: _irAHoy,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0x26D71921),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFD71921)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.today, size: 14, color: Colors.white),
                        SizedBox(width: 5),
                        Text(
                          'HOY',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // TARJETA DE CALENDARIO MENSUAL CON PUNTOS (INSPIRADO EN APP UMH)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              children: [
                // Cabecera oscura del mes (< NOV 2026 >) y días de la semana
                Container(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                  decoration: const BoxDecoration(
                    color: Color(0xFF1F1F26),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(15),
                      topRight: Radius.circular(15),
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            onPressed: () => _cambiarMes(-1),
                            icon: const Icon(Icons.chevron_left,
                                color: Colors.white70),
                          ),
                          Text(
                            mesTitulo,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: Colors.white,
                            ),
                          ),
                          IconButton(
                            onPressed: () => _cambiarMes(1),
                            icon: const Icon(Icons.chevron_right,
                                color: Colors.white70),
                          ),
                        ],
                      ),
                      Row(
                        children: _diasCabecera
                            .map(
                              (d) => Expanded(
                                child: Center(
                                  child: Text(
                                    d,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                  ),
                ),

                // Cuadrícula de 5 semanas con círculo rojo de selección y puntos debajo
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                  child: GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: celdas.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 7,
                      childAspectRatio: 0.92,
                    ),
                    itemBuilder: (context, idx) {
                      final fechaCelda = celdas[idx];
                      final bool esMesActual =
                          fechaCelda.month == _mesVisible.month;
                      final bool esSeleccionado =
                          fechaCelda.year == _diaSeleccionado.year &&
                              fechaCelda.month == _diaSeleccionado.month &&
                              fechaCelda.day == _diaSeleccionado.day;
                      final bool esHoy = fechaCelda.year == hoy.year &&
                          fechaCelda.month == hoy.month &&
                          fechaCelda.day == hoy.day;

                      final tareasCelda = _tareasDeFecha(fechaCelda);

                      return GestureDetector(
                        onTap: () {
                          setState(() {
                            _diaSeleccionado = fechaCelda;
                            if (!esMesActual) {
                              _mesVisible = DateTime(
                                  fechaCelda.year, fechaCelda.month, 1);
                            }
                          });
                        },
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: esSeleccionado
                                    ? const Color(0xFFD71921)
                                    : Colors.transparent,
                                shape: BoxShape.circle,
                                border: (!esSeleccionado && esHoy)
                                    ? Border.all(
                                        color: const Color(0xFFD71921),
                                        width: 1.5)
                                    : null,
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                '${fechaCelda.day}',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: (esSeleccionado || esHoy)
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                  color: esSeleccionado
                                      ? Colors.white
                                      : (esHoy
                                          ? const Color(0xFFFF6B6B)
                                          : (esMesActual
                                              ? Colors.white
                                              : Colors.white24)),
                                ),
                              ),
                            ),
                            const SizedBox(height: 3),
                            // Puntos debajo del número (estilo UMH)
                            SizedBox(
                              height: 6,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: tareasCelda.take(4).map((t) {
                                  final est = _estadoTarea(t);
                                  Color dotColor;
                                  if (est == 'completada') {
                                    dotColor = const Color(0xFF22C55E);
                                  } else if (est == 'no_realizada') {
                                    dotColor = Colors.white38;
                                  } else {
                                    dotColor = const Color(0xFFF59E0B);
                                  }
                                  return Container(
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 1.2),
                                    width: 4.5,
                                    height: 4.5,
                                    decoration: BoxDecoration(
                                      color: dotColor,
                                      shape: BoxShape.circle,
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),

                // Leyenda inferior de puntos
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.circle, size: 7, color: Color(0xFFF59E0B)),
                      SizedBox(width: 4),
                      Text('Por realizar',
                          style:
                              TextStyle(fontSize: 10.5, color: Colors.white54)),
                      SizedBox(width: 12),
                      Icon(Icons.circle, size: 7, color: Color(0xFF22C55E)),
                      SizedBox(width: 4),
                      Text('Realizadas',
                          style:
                              TextStyle(fontSize: 10.5, color: Colors.white54)),
                      SizedBox(width: 12),
                      Icon(Icons.circle, size: 7, color: Colors.white38),
                      SizedBox(width: 4),
                      Text('No realizadas',
                          style:
                              TextStyle(fontSize: 10.5, color: Colors.white54)),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // TARJETA INFERIOR ESTILO UMH (CABECERA OSCURA CON FLECHAS < > + DETALLE DEL DÍA)
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF18181B),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Cabecera estilo barra UMH con navegación día anterior / siguiente
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  decoration: const BoxDecoration(
                    color: Color(0xFF23232B),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(15),
                      topRight: Radius.circular(15),
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => _cambiarDia(-1),
                        icon: const Icon(Icons.chevron_left,
                            color: Colors.white),
                      ),
                      Expanded(
                        child: Text(
                          'RESUMEN DEL ${DateFormat('dd/MM/yyyy').format(_diaSeleccionado)} (${tareasDia.length})',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => _cambiarDia(1),
                        icon: const Icon(Icons.chevron_right,
                            color: Colors.white),
                      ),
                    ],
                  ),
                ),

                if (tareasDia.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(26),
                    child: Center(
                      child: Text(
                        'No hay tareas programadas ni realizadas para este día.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white54, fontSize: 13.5),
                      ),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (pendientesDia.isNotEmpty) ...[
                          const Text(
                            'POR REALIZAR',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: Color(0xFFF59E0B),
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...pendientesDia.map((t) => _tarjetaTareaDia(t)),
                          const SizedBox(height: 10),
                        ],
                        if (realizadasDia.isNotEmpty) ...[
                          const Text(
                            'REALIZADAS',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: Color(0xFF22C55E),
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...realizadasDia.map((t) => _tarjetaTareaDia(t)),
                          const SizedBox(height: 10),
                        ],
                        if (noRealizadasDia.isNotEmpty) ...[
                          const Text(
                            'NO REALIZADAS',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: Colors.white54,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ...noRealizadasDia.map((t) => _tarjetaTareaDia(t)),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tarjetaTareaDia(dynamic t) {
    final String titulo = (t['titulo'] ?? 'Tarea').toString();
    final String hora = (t['hora'] ?? 'No especificada').toString();
    final String ubicacion = (t['ubicacion'] ?? 'No especificada').toString();
    final String etiqueta = (t['etiqueta'] ?? 'Personal').toString();
    final String estado = _estadoTarea(t);

    IconData iconoEstado;
    Color colorEstado;
    if (estado == 'completada') {
      iconoEstado = Icons.check_circle;
      colorEstado = const Color(0xFF22C55E);
    } else if (estado == 'no_realizada') {
      iconoEstado = Icons.cancel;
      colorEstado = Colors.white38;
    } else {
      iconoEstado = Icons.radio_button_unchecked;
      colorEstado = const Color(0xFFF59E0B);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF121215),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(iconoEstado, color: colorEstado, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titulo,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    decoration: estado == 'completada'
                        ? TextDecoration.lineThrough
                        : TextDecoration.none,
                    color: estado == 'pendiente'
                        ? Colors.white
                        : Colors.white60,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.access_time,
                        size: 14, color: Colors.white54),
                    const SizedBox(width: 6),
                    Text(
                      '$hora  ·  $etiqueta',
                      style: const TextStyle(
                          fontSize: 12.5, color: Colors.white70),
                    ),
                  ],
                ),
                if (ubicacion.isNotEmpty &&
                    ubicacion != 'No especificada') ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.location_on_outlined,
                          size: 14, color: Colors.white54),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          ubicacion,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert, size: 18, color: Colors.white54),
            color: const Color(0xFF1F1F24),
            onSelected: (nuevoEst) =>
                _cambiarEstadoDesdeCalendario(t, nuevoEst),
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'pendiente', child: Text('Marcar como pendiente')),
              PopupMenuItem(
                  value: 'completada', child: Text('Marcar como realizada')),
              PopupMenuItem(
                  value: 'no_realizada',
                  child: Text('Marcar como no realizada')),
            ],
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// PANTALLA 4: MI DIARIO
// ============================================================================
class DiarioScreen extends StatefulWidget {
  const DiarioScreen({super.key});

  @override
  State<DiarioScreen> createState() => _DiarioScreenState();
}

class _DiarioScreenState extends State<DiarioScreen> {
  List<dynamic> _entradas = [];
  bool _cargando = true;
  String _busqueda = '';
  int _resetSwipeCounter = 0;

  @override
  void initState() {
    super.initState();
    _cargarDiario();
  }

  Future<void> _cargarDiario() async {
    setState(() => _cargando = true);
    final datos = await ApiService.obtenerDiario();
    if (!mounted) return;
    setState(() {
      _entradas = datos;
      _cargando = false;
    });
  }

  String _formatearSoloDia(dynamic raw) {
    if (raw == null) return '';
    final parsed = DateTime.tryParse(raw.toString());
    if (parsed == null) return raw.toString().split(' ').first;
    return DateFormat('dd/MM/yyyy').format(parsed.toLocal());
  }

  Future<void> _editarEntradaDiario(dynamic d) async {
    final contenidoCtrl =
        TextEditingController(text: (d['contenido'] ?? '').toString());
    final resumenCtrl =
        TextEditingController(text: (d['resumen_ia'] ?? '').toString());

    final guardado = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF18181B),
        title: const Text('Editar entrada del diario',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: resumenCtrl,
                decoration: const InputDecoration(labelText: 'Resumen'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: contenidoCtrl,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Contenido'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFD71921)),
            onPressed: () => Navigator.pop(ctx, true),
            child:
                const Text('Guardar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (guardado == true) {
      final id = (d['id'] ?? '').toString();
      final Map cambios = {
        'resumen_ia': resumenCtrl.text.trim(),
        'contenido': contenidoCtrl.text.trim(),
      };
      final ok = await ApiService.actualizarDiario(id, cambios);
      if (ok && mounted) {
        setState(() {
          d.addAll(cambios);
          _resetSwipeCounter++;
        });
      }
    } else if (mounted) {
      setState(() => _resetSwipeCounter++);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    final filtradas = _entradas.where((d) {
      if (_busqueda.trim().isEmpty) return true;
      final q = _busqueda.toLowerCase();
      final texto =
          '${d['contenido'] ?? ''} ${d['resumen_ia'] ?? ''} ${d['categoria'] ?? ''}'
              .toLowerCase();
      return texto.contains(q);
    }).toList();

    return RefreshIndicator(
      onRefresh: _cargarDiario,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          TextField(
            onChanged: (v) => setState(() => _busqueda = v),
            decoration: InputDecoration(
              hintText: 'Buscar en tu diario (/recordar)...',
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              filled: true,
              fillColor: const Color(0xFF18181B),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Color(0xFF27272A)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            '↔ Desliza a la derecha para EDITAR · a la izquierda para ELIMINAR',
            style: TextStyle(fontSize: 11, color: Colors.white38),
          ),
          const SizedBox(height: 10),
          if (filtradas.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 80),
              child: Center(
                child: Text(
                  'No hay recuerdos guardados.\nUsa el botón /recordar en el chat para añadir uno.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white54),
                ),
              ),
            )
          else
            ...filtradas.map((d) {
              final String id = (d['id'] ?? '').toString();
              final String contenido = (d['contenido'] ?? '').toString();
              final String resumen = (d['resumen_ia'] ?? '').toString();
              final String categoria =
                  (d['categoria'] ?? 'Reflexión').toString();
              final String animo = (d['estado_animo'] ?? 'Neutral').toString();
              final String fecha = _formatearSoloDia(d['created']);

              return Dismissible(
                key: ValueKey('${id}_$_resetSwipeCounter'),
                background: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.centerLeft,
                  child: const Icon(Icons.edit, color: Colors.white),
                ),
                secondaryBackground: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD71921),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.centerRight,
                  child: const Icon(Icons.delete_outline, color: Colors.white),
                ),
                confirmDismiss: (direction) async {
                  if (direction == DismissDirection.startToEnd) {
                    Future.microtask(() => _editarEntradaDiario(d));
                    return false;
                  } else {
                    return await ApiService.eliminarDiario(id);
                  }
                },
                onDismissed: (_) {
                  setState(
                      () => _entradas.removeWhere((item) => item['id'] == id));
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF18181B),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0x26D71921),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              categoria,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFFF6B6B),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0x1AFFFFFF),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              animo,
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.white70),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            fecha,
                            style: const TextStyle(
                                fontSize: 11, color: Colors.white38),
                          ),
                        ],
                      ),
                      if (resumen.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(
                          resumen,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        contenido,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

// ============================================================================
// PANTALLA 5: GESTOR DE NOTIFICACIONES
// ============================================================================
class NotificacionesScreen extends StatefulWidget {
  final Future<void> Function(String idNotif) onDispararNotificacion;

  const NotificacionesScreen({
    super.key,
    required this.onDispararNotificacion,
  });

  @override
  State<NotificacionesScreen> createState() => _NotificacionesScreenState();
}

class _NotificacionesScreenState extends State<NotificacionesScreen> {
  List<dynamic> _notificaciones = [];
  bool _cargando = true;
  int _resetSwipeCounter = 0;

  @override
  void initState() {
    super.initState();
    _cargarNotificaciones();
  }

  Future<void> _cargarNotificaciones() async {
    setState(() => _cargando = true);
    final datos = await ApiService.obtenerNotificaciones();
    if (!mounted) return;
    setState(() {
      _notificaciones = datos;
      _cargando = false;
    });
    NotificacionesBridge.sincronizarTodoConAndroid();
  }

  Future<void> _toggleActiva(dynamic n, bool valor) async {
    final String id = (n['id'] ?? '').toString();
    setState(() => n['activa'] = valor);
    if (id.isNotEmpty) {
      await ApiService.actualizarNotificacion(id, {'activa': valor});
      NotificacionesBridge.sincronizarTodoConAndroid();
    }
  }

  Future<void> _mostrarDialogoNotificacion({dynamic notifExistente}) async {
    final bool esEdicion = notifExistente != null;
    final tituloCtrl = TextEditingController(
      text: esEdicion ? (notifExistente['titulo'] ?? '').toString() : '',
    );
    final horaCtrl = TextEditingController(
      text: esEdicion ? (notifExistente['hora'] ?? '08:00').toString() : '08:00',
    );
    final instruccionCtrl = TextEditingController(
      text: esEdicion ? (notifExistente['instruccion'] ?? '').toString() : '',
    );

    String fechaActual = esEdicion
        ? (notifExistente['fecha'] ?? 'Todos los días').toString()
        : 'Todos los días';
    bool activaSel =
        esEdicion ? (notifExistente['activa'] != false) : true;

    final guardado = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              backgroundColor: const Color(0xFF18181B),
              title: Text(
                esEdicion ? 'Editar notificación' : 'Nueva notificación',
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: tituloCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre de la notificación',
                        hintText: 'Ej: Revisar correo / Beber agua',
                      ),
                    ),
                    const SizedBox(height: 12),
                    InkWell(
                      onTap: () async {
                        final partes = horaCtrl.text.split(':');
                        final hInicial = int.tryParse(partes.first) ?? 8;
                        final mInicial = partes.length > 1
                            ? (int.tryParse(partes[1]) ?? 0)
                            : 0;
                        final picked = await showTimePicker(
                          context: context,
                          initialTime:
                              TimeOfDay(hour: hInicial, minute: mInicial),
                        );
                        if (picked != null) {
                          final hh = picked.hour.toString().padLeft(2, '0');
                          final mm = picked.minute.toString().padLeft(2, '0');
                          setStateDialog(() {
                            horaCtrl.text = '$hh:$mm';
                          });
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF222227),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.access_time,
                                size: 16, color: Color(0xFFF59E0B)),
                            const SizedBox(width: 8),
                            Text(
                              'Hora: ${horaCtrl.text}',
                              style: const TextStyle(fontSize: 13.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Fecha o frecuencia:',
                      style: TextStyle(fontSize: 12, color: Colors.white70),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Todos los días'),
                          selected:
                              fechaActual.toLowerCase() == 'todos los días' ||
                                  fechaActual.toLowerCase() == 'todos los dias',
                          onSelected: (_) {
                            setStateDialog(
                                () => fechaActual = 'Todos los días');
                          },
                        ),
                        const SizedBox(width: 8),
                        ActionChip(
                          avatar: const Icon(Icons.calendar_today, size: 15),
                          label: Text(
                            fechaActual.toLowerCase().contains('todos')
                                ? 'Elegir fecha'
                                : fechaActual,
                          ),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: DateTime.now(),
                              firstDate: DateTime(2024),
                              lastDate: DateTime(2035),
                            );
                            if (picked != null) {
                              setStateDialog(() {
                                fechaActual =
                                    DateFormat('dd/MM/yyyy').format(picked);
                              });
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: instruccionCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Qué quieres que diga o haga',
                        hintText: 'Ej: Recuérdame tomar las vitaminas',
                      ),
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Notificación activa',
                          style: TextStyle(fontSize: 13.5)),
                      value: activaSel,
                      activeThumbColor: const Color(0xFF22C55E),
                      onChanged: (v) => setStateDialog(() => activaSel = v),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancelar'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFD71921)),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Guardar',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );

    if (guardado == true) {
      final String tit = tituloCtrl.text.trim().isNotEmpty
          ? tituloCtrl.text.trim()
          : 'Notificación ${horaCtrl.text.trim()}';
      final Map datos = {
        'titulo': tit,
        'hora': horaCtrl.text.trim(),
        'fecha': fechaActual,
        'instruccion': instruccionCtrl.text.trim().isNotEmpty
            ? instruccionCtrl.text.trim()
            : tit,
        'activa': activaSel,
      };

      if (esEdicion) {
        final String id = (notifExistente['id'] ?? '').toString();
        final ok = await ApiService.actualizarNotificacion(id, datos);
        if (ok && mounted) {
          setState(() {
            notifExistente.addAll(datos);
            _resetSwipeCounter++;
          });
          NotificacionesBridge.sincronizarTodoConAndroid();
        }
      } else {
        final ok = await ApiService.crearNotificacion(datos);
        if (ok && mounted) {
          await _cargarNotificaciones();
        }
      }
    } else if (mounted) {
      setState(() => _resetSwipeCounter++);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cargando) {
      return const Center(child: CircularProgressIndicator());
    }

    return RefreshIndicator(
      onRefresh: _cargarNotificaciones,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'NOTIFICACIONES PROGRAMADAS',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: Colors.white70,
                  ),
                ),
              ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFD71921),
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
                onPressed: () => _mostrarDialogoNotificacion(),
                icon: const Icon(Icons.add, size: 17),
                label: const Text('Nueva', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            '↔ Desliza a la derecha para EDITAR · a la izquierda para ELIMINAR',
            style: TextStyle(fontSize: 11, color: Colors.white38),
          ),
          const SizedBox(height: 12),
          if (_notificaciones.isEmpty)
            Container(
              padding: const EdgeInsets.all(30),
              decoration: BoxDecoration(
                color: const Color(0xFF18181B),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: const Center(
                child: Text(
                  'No hay notificaciones configuradas.',
                  style: TextStyle(color: Colors.white54),
                ),
              ),
            )
          else
            ..._notificaciones.map((n) {
              final String id = (n['id'] ?? '').toString();
              final String titulo =
                  (n['titulo'] ?? 'Notificación').toString();
              final String fecha =
                  (n['fecha'] ?? 'Todos los días').toString();
              final String hora = (n['hora'] ?? '08:00').toString();
              final String instruccion = (n['instruccion'] ?? '').toString();
              final bool activa = n['activa'] != false;

              return Dismissible(
                key: ValueKey('${id}_$_resetSwipeCounter'),
                background: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.centerLeft,
                  child: const Row(
                    children: [
                      Icon(Icons.edit, color: Colors.white),
                      SizedBox(width: 8),
                      Text('EDITAR',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                    ],
                  ),
                ),
                secondaryBackground: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: const Color(0xFFD71921),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.centerRight,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text('ELIMINAR',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                      SizedBox(width: 8),
                      Icon(Icons.delete_outline, color: Colors.white),
                    ],
                  ),
                ),
                confirmDismiss: (direction) async {
                  if (direction == DismissDirection.startToEnd) {
                    Future.microtask(
                        () => _mostrarDialogoNotificacion(notifExistente: n));
                    return false;
                  } else {
                    final ok = await ApiService.eliminarNotificacion(id);
                    if (ok) {
                      NotificacionesBridge.sincronizarTodoConAndroid();
                    }
                    return ok;
                  }
                },
                onDismissed: (_) {
                  setState(() =>
                      _notificaciones.removeWhere((item) => item['id'] == id));
                },
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF18181B),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: activa
                          ? const Color(0x66F59E0B)
                          : const Color(0xFF27272A),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            activa
                                ? Icons.notifications_active
                                : Icons.notifications_off_outlined,
                            color: activa
                                ? const Color(0xFFF59E0B)
                                : Colors.white38,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              titulo,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.bold,
                                color: activa ? Colors.white : Colors.white54,
                              ),
                            ),
                          ),
                          Switch(
                            value: activa,
                            activeThumbColor: const Color(0xFF22C55E),
                            onChanged: (val) => _toggleActiva(n, val),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFF222227),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '📅 $fecha',
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.white70),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0x26F59E0B),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '🕒 $hora',
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFFF59E0B)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        instruccion,
                        style: const TextStyle(
                          fontSize: 13.5,
                          height: 1.35,
                          color: Colors.white70,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton.icon(
                            onPressed: () => _mostrarDialogoNotificacion(
                                notifExistente: n),
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('Editar',
                                style: TextStyle(fontSize: 12)),
                          ),
                          const SizedBox(width: 6),
                          OutlinedButton.icon(
                            onPressed: () =>
                                widget.onDispararNotificacion(id),
                            icon: const Icon(Icons.send_rounded,
                                size: 15, color: Color(0xFF22C55E)),
                            label: const Text(
                              'Recibir ahora en Chat IA',
                              style: TextStyle(
                                  fontSize: 12, color: Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}