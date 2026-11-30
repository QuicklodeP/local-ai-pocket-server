from flask import Flask, request, jsonify
import requests
import json
import os
import re
import calendar
from datetime import datetime, timedelta

app = Flask(__name__)

# Configuración mediante variables de entorno (con valores por defecto seguros para local)
POCKETBASE_URL = os.getenv("POCKETBASE_URL", "http://127.0.0.1:8090")
LLAMA_URL = os.getenv("LLAMA_URL", "http://127.0.0.1:8080/v1/chat/completions")
LLAMA_API_KEY = os.getenv("LLAMA_API_KEY", "TU_API_KEY_AQUI")

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DATA_DIR = os.path.join(BASE_DIR, "data")
NOTIF_LIST_PATH = os.path.join(DATA_DIR, "notificaciones_lista.json")
PERIODICAS_PATH = os.path.join(DATA_DIR, "tareas_periodicas.json")

ETIQUETAS_VALIDAS = ["Gimnasio", "Trabajo", "Estudio", "Personal"]
PRIORIDADES_VALIDAS = ["alta", "media", "baja"]
CATEGORIAS_DIARIO_VALIDAS = ["Reflexión", "Proyecto", "Universidad", "Personal", "Idea"]
ANIMOS_VALIDOS = ["Motivado", "Concentrado", "Tranquilo", "Cansado", "Agobiado", "Neutral"]

DIAS_SEMANA_ES = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]


def limpiar_texto_respuesta(texto):
    if not texto:
        return ""
    limpio = str(texto).replace("**", "").replace("*", "").replace("#", "")
    return limpio.strip().strip('"').strip("'")


def limpiar_opcion(valor, validas, por_defecto):
    if not valor:
        return por_defecto
    texto = str(valor).strip()
    primera = re.split(r"[/|,:]", texto)[0].strip()
    for v in validas:
        if v.lower() in primera.lower():
            return v
    return por_defecto


def extraer_json(texto):
    inicio = texto.find("{")
    fin = texto.rfind("}")
    if inicio != -1 and fin != -1:
        return json.loads(texto[inicio:fin + 1])
    raise ValueError("JSON no encontrado")


def generar_calendario_referencia(ahora):
    lineas = []
    for i in range(7):
        dia = ahora + timedelta(days=i)
        nombre_dia = DIAS_SEMANA_ES[dia.weekday()]
        etiqueta = "Hoy" if i == 0 else ("Mañana" if i == 1 else f"Próximo {nombre_dia}")
        lineas.append(f"- {etiqueta} ({nombre_dia}): {dia.strftime('%Y-%m-%d')}")
    return "\n".join(lineas)


def extraer_hora_determinista(texto):
    t = texto.lower()
    m = re.search(r"\b(\d{1,2}):(\d{2})\b", t)
    if m:
        h, mm = int(m.group(1)), int(m.group(2))
        if 0 <= h <= 23 and 0 <= mm <= 59:
            return f"{h:02d}:{mm:02d}"
    m2 = re.search(r"a las\s+(\d{1,2})(?!\s*:)", t)
    if m2:
        h = int(m2.group(1))
        if 0 <= h <= 23:
            return f"{h:02d}:00"
    return None


def extraer_dias_semana_determinista(texto):
    t = texto.lower()
    dias = set()
    if "de lunes a viernes" in t or "entre semana" in t:
        dias.update([0, 1, 2, 3, 4])
    if "fin de semana" in t or "fines de semana" in t:
        dias.update([5, 6])

    patrones = [
        (r"\blunes\b", 0),
        (r"\bmartes\b", 1),
        (r"\bmi[eé]rcoles\b", 2),
        (r"\bjueves\b", 3),
        (r"\bviernes\b", 4),
        (r"\bs[aá]bados?\b", 5),
        (r"\bdomingos?\b", 6),
    ]
    for patron, idx in patrones:
        if re.search(patron, t):
            dias.add(idx)

    return sorted(list(dias))


# ==========================================
# ALMACENAMIENTO DE NOTIFICACIONES
# ==========================================
def cargar_notificaciones():
    if os.path.exists(NOTIF_LIST_PATH):
        try:
            with open(NOTIF_LIST_PATH, "r", encoding="utf-8") as f:
                datos = json.load(f)
                if isinstance(datos, list):
                    return datos
        except Exception:
            pass

    por_defecto = [
        {
            "id": "notif_resumen_0800",
            "titulo": "Resumen del día",
            "fecha": "Todos los días",
            "hora": "08:00",
            "instruccion": "Todos los días a las 08:00 dime las tareas que hay para hoy",
            "activa": True,
            "ultimo_envio_fecha": ""
        }
    ]
    guardar_notificaciones(por_defecto)
    return por_defecto


def guardar_notificaciones(lista):
    os.makedirs(os.path.dirname(NOTIF_LIST_PATH), exist_ok=True)
    with open(NOTIF_LIST_PATH, "w", encoding="utf-8") as f:
        json.dump(lista, f, ensure_ascii=False, indent=2)


# ==========================================
# ALMACENAMIENTO Y SINCRONIZACIÓN DE TAREAS PERIÓDICAS
# ==========================================
def cargar_periodicas():
    if os.path.exists(PERIODICAS_PATH):
        try:
            with open(PERIODICAS_PATH, "r", encoding="utf-8") as f:
                datos = json.load(f)
                if isinstance(datos, list):
                    return datos
        except Exception:
            pass
    return []


def guardar_periodicas(lista):
    os.makedirs(os.path.dirname(PERIODICAS_PATH), exist_ok=True)
    with open(PERIODICAS_PATH, "w", encoding="utf-8") as f:
        json.dump(lista, f, ensure_ascii=False, indent=2)


def sincronizar_tareas_periodicas(ahora=None, solo_desde_hoy_id=None):
    if ahora is None:
        ahora = datetime.now()
    lista = cargar_periodicas()
    if not lista:
        return 0

    hoy_fecha = ahora.date()
    inicio_semana = hoy_fecha - timedelta(days=hoy_fecha.weekday())
    dias_semana_actual = [inicio_semana + timedelta(days=i) for i in range(7)]

    existentes = set()
    try:
        r = requests.get(f"{POCKETBASE_URL}/api/collections/tareas/records?perPage=200&sort=-created", timeout=5)
        if r.status_code == 200:
            for t in r.json().get("items", []):
                clave = (
                    str(t.get("titulo", "")).strip().lower(),
                    str(t.get("fecha_limite", "")).strip()[:10]
                )
                existentes.add(clave)
    except Exception:
        pass

    creadas = 0
    hubo_cambios = False

    for regla in lista:
        if not regla.get("activa", True):
            continue

        frecuencia = str(regla.get("frecuencia", "semanal")).lower().strip()
        dias_semana = regla.get("dias_semana", [])
        if not isinstance(dias_semana, list):
            dias_semana = []
        dias_semana = [int(d) for d in dias_semana if str(d).isdigit() and 0 <= int(d) <= 6]

        try:
            dia_mes = int(regla.get("dia_mes", 1))
        except Exception:
            dia_mes = 1
        dia_mes = max(1, min(31, dia_mes))

        generadas = regla.get("fechas_generadas", [])
        if not isinstance(generadas, list):
            generadas = []

        titulo = str(regla.get("titulo", "Tarea periódica")).strip()
        etiqueta = limpiar_opcion(regla.get("etiqueta"), ETIQUETAS_VALIDAS, "Personal")
        prioridad = limpiar_opcion(regla.get("prioridad"), PRIORIDADES_VALIDAS, "media").lower()
        hora = str(regla.get("hora") or "No especificada").strip()
        ubicacion = str(regla.get("ubicacion") or "No especificada").strip()

        for dia in dias_semana_actual:
            if solo_desde_hoy_id and regla.get("id") == solo_desde_hoy_id and dia < hoy_fecha:
                continue

            coincide = False
            if frecuencia == "diaria":
                coincide = True
            elif frecuencia == "semanal":
                coincide = dia.weekday() in dias_semana
            elif frecuencia == "mensual":
                ultimo_dia = calendar.monthrange(dia.year, dia.month)[1]
                dia_objetivo = min(dia_mes, ultimo_dia)
                coincide = (dia.day == dia_objetivo)

            if not coincide:
                continue

            fecha_str = dia.strftime("%Y-%m-%d")
            if fecha_str in generadas:
                continue

            clave = (titulo.lower(), fecha_str)
            if clave in existentes:
                generadas.append(fecha_str)
                hubo_cambios = True
                continue

            nueva_tarea = {
                "titulo": titulo,
                "estado": "pendiente",
                "prioridad": prioridad,
                "etiqueta": etiqueta,
                "fecha_limite": fecha_str,
                "hora": hora,
                "ubicacion": ubicacion
            }
            try:
                r_pb = requests.post(
                    f"{POCKETBASE_URL}/api/collections/tareas/records",
                    json=nueva_tarea,
                    timeout=5
                )
                if r_pb.status_code in [200, 201]:
                    generadas.append(fecha_str)
                    existentes.add(clave)
                    creadas += 1
                    hubo_cambios = True
            except Exception:
                pass

        regla["fechas_generadas"] = generadas[-60:]

    if hubo_cambios:
        guardar_periodicas(lista)

    return creadas


def obtener_memoria_activa():
    try:
        r = requests.get(
            f"{POCKETBASE_URL}/api/collections/memoria/records?sort=-created&perPage=100",
            timeout=4
        )
        if r.status_code == 200:
            items = r.json().get("items", [])
            reglas = []
            for item in items:
                if item.get("activa", True) is False:
                    continue
                contenido = (item.get("contenido") or item.get("regla") or "").strip()
                categoria = (item.get("categoria") or "Estilo").strip()
                if contenido:
                    reglas.append(f"[{categoria}] {contenido}")
            return reglas
    except Exception:
        pass
    return []


def llamar_qwen(mensajes, temperatura=0.1, max_tokens=250):
    headers = {
        "Content-Type": "application/json",
        "Authorization": f"Bearer {LLAMA_API_KEY}"
    }
    payload = {
        "model": "qwen",
        "messages": mensajes,
        "temperature": temperatura,
        "max_tokens": max_tokens
    }
    r = requests.post(LLAMA_URL, headers=headers, json=payload, timeout=60)
    r.raise_for_status()
    return r.json()["choices"][0]["message"]["content"].strip()


def es_pregunta_o_consulta(texto):
    t = texto.lower().strip()
    if "?" in t or "¿" in t:
        return True
    inicios_consulta = (
        "qué ", "que ", "cómo ", "como ", "cuál", "cual", "cuándo", "cuando",
        "dónde", "donde", "quién", "quien", "cuántas", "cuantas", "cuántos", "cuantos",
        "dime ", "muéstrame", "muestrame", "enséñame", "enseñame", "tengo algo",
        "hay algo", "cuéntame", "cuentame", "qué tal", "que tal", "resumen"
    )
    return t.startswith(inicios_consulta)


def es_peticion_periodica(texto):
    t = texto.lower()
    patrones = [
        "todos los días", "todos los dias", "cada día", "cada dia", "diariamente",
        "todos los lunes", "todos los martes", "todos los miércoles", "todos los miercoles",
        "todos los jueves", "todos los viernes", "todos los sábados", "todos los sabados",
        "todos los domingos", "cada semana", "todas las semanas", "semanalmente",
        "todos los meses", "cada mes", "mensualmente", "de cada mes",
        "tarea periódica", "tarea periodica", "de lunes a viernes", "entre semana",
        "todos los fines de semana", "cada fin de semana"
    ]
    return any(p in t for p in patrones)


def es_peticion_tarea(texto):
    t = texto.lower().strip()
    patrones_obligacion = [
        "tengo que", "hay que", "debo ", "he de ", "necesito ",
        "recuérdame", "recuerdame", "apunta ", "apúntame", "apuntame",
        "añade ", "anade ", "agendar", "agenda ", "no olvidar",
        "tengo una cita", "tengo cita", "tengo reunión", "tengo reunion",
        "tengo examen", "tengo clase", "tengo médico", "tengo medico"
    ]
    if any(p in t for p in patrones_obligacion):
        return True

    if re.search(r"(?:a las\s+\d{1,2}|\b\d{1,2}:\d{2}\b)", t):
        return True

    verbos_inicio = (
        "comprar ", "revisar ", "estudiar ", "entrenar ", "llamar ",
        "enviar ", "entregar ", "preparar ", "pagar ", "limpiar ",
        "terminar ", "acabar ", "recoger ", "llevar ", "ir a ", "hacer "
    )
    if t.startswith(verbos_inicio):
        return True

    return False


def clasificar_intencion(texto):
    t = texto.lower().strip()
    saludos = ["hola", "buenos días", "buenos dias", "buenas", "hey", "qué tal", "que tal", "gracias", "ok", "vale"]
    if t in saludos:
        return "CONSULTA"

    if es_pregunta_o_consulta(texto):
        return "CONSULTA"

    if es_peticion_periodica(texto):
        return "TAREA_PERIODICA"

    if es_peticion_tarea(texto):
        return "TAREA"

    if len(t.split()) <= 2:
        return "CONSULTA"

    prompt_router = """Clasifica el mensaje del usuario en EXACTAMENTE UNA de estas 3 palabras:
- TAREA_PERIODICA: el usuario pide una tarea repetitiva (diaria, semanal o mensual).
- TAREA: el usuario indica una acción pendiente, recado, cita, compra, estudio, correo o entrenamiento por hacer.
- CONSULTA: el usuario saluda, conversa o pide información sobre sus tareas, diario o preferencias.

Ejemplos:
"Hoy a las 19:16 tengo que revisar un correo urgente" -> TAREA
"Mañana comprar limones" -> TAREA
"El viernes entregar práctica de robótica" -> TAREA
"Todos los martes entrenar espalda a las 20:00" -> TAREA_PERIODICA
"Cada mes pagar el alquiler el día 1" -> TAREA_PERIODICA
"¿Qué tengo pendiente hoy?" -> CONSULTA
"Hola, buenas tardes" -> CONSULTA

Responde ÚNICAMENTE con una palabra: TAREA_PERIODICA, TAREA o CONSULTA."""

    try:
        salida = llamar_qwen([
            {"role": "system", "content": prompt_router},
            {"role": "user", "content": texto}
        ], temperatura=0.0, max_tokens=12).upper()

        if "TAREA_PERIODICA" in salida or "PERIODICA" in salida:
            return "TAREA_PERIODICA"
        if "TAREA" in salida:
            return "TAREA"
        return "CONSULTA"
    except Exception:
        return "CONSULTA"


def aplicar_estilo_respuesta(mensaje_usuario, accion_realizada, reglas):
    if not reglas:
        return limpiar_texto_respuesta(accion_realizada)

    bloque_reglas = "\n".join([f"- {r}" for r in reglas])
    prompt_estilo = f"""Eres el asistente personal del usuario.
Dato exacto que debes comunicar sin alterar números, títulos, días ni fechas: {accion_realizada}

REGLAS DE ESTILO Y PREFERENCIAS ACTIVAS (OBLIGATORIO CUMPLIRLAS):
{bloque_reglas}

Confirma al usuario la acción realizada en 1 o 2 frases naturales en español aplicando sus reglas de estilo y manteniendo exactamente los mismos días, fecha y hora indicados arriba. Prohibido usar asteriscos (**)."""

    try:
        resp = llamar_qwen([
            {"role": "system", "content": prompt_estilo},
            {"role": "user", "content": mensaje_usuario}
        ], temperatura=0.2, max_tokens=120)
        return limpiar_texto_respuesta(resp)
    except Exception:
        return limpiar_texto_respuesta(accion_realizada)


def ejecutar_tarea_periodica(texto_usuario, ahora, reglas):
    prompt_per = """Extrae los metadatos de la tarea periódica y devuelve ÚNICAMENTE un objeto JSON válido.

Campos obligatorios:
- "titulo": nombre corto y accionable de la tarea (máximo 7 palabras)
- "etiqueta": elige SOLO UNA entre ["Gimnasio", "Trabajo", "Estudio", "Personal"]
- "prioridad": elige SOLO UNA entre ["alta", "media", "baja"]
- "ubicacion": lugar físico mencionado o "No especificada"

JSON:"""

    try:
        raw = llamar_qwen([
            {"role": "system", "content": prompt_per},
            {"role": "user", "content": texto_usuario}
        ], temperatura=0.0, max_tokens=150)
        datos = extraer_json(raw)
    except Exception:
        datos = {}

    t = texto_usuario.lower()

    dias_detectados = extraer_dias_semana_determinista(texto_usuario)
    es_diaria = any(p in t for p in ["todos los días", "todos los dias", "cada día", "cada dia", "diariamente", "diaria"])
    es_mensual = any(p in t for p in ["todos los meses", "cada mes", "mensualmente", "mensual", "de cada mes"])

    if dias_detectados:
        frecuencia = "semanal"
        dias_semana = dias_detectados
    elif es_diaria:
        frecuencia = "diaria"
        dias_semana = []
    elif es_mensual:
        frecuencia = "mensual"
        dias_semana = []
    else:
        frecuencia = "semanal"
        dias_semana = [ahora.weekday()]

    dia_mes = ahora.day
    m_dia = re.search(r"(?:d[ií]a\s+|el\s+)(\d{1,2})(?!\s*:)", t)
    if m_dia:
        val_dia = int(m_dia.group(1))
        if 1 <= val_dia <= 31:
            dia_mes = val_dia

    hora = extraer_hora_determinista(texto_usuario) or "No especificada"

    etiqueta = limpiar_opcion(datos.get("etiqueta"), ETIQUETAS_VALIDAS, "Personal")
    prioridad = limpiar_opcion(datos.get("prioridad"), PRIORIDADES_VALIDAS, "media").lower()
    if any(p in t for p in ["urgente", "sin falta", "prioridad alta", "muy importante"]):
        prioridad = "alta"

    titulo = (datos.get("titulo") or texto_usuario).strip()
    ubicacion = str(datos.get("ubicacion") or "No especificada").strip()

    nueva_id = f"per_{int(ahora.timestamp())}"
    nueva_regla = {
        "id": nueva_id,
        "titulo": titulo,
        "frecuencia": frecuencia,
        "dias_semana": dias_semana,
        "dia_mes": dia_mes,
        "hora": hora,
        "etiqueta": etiqueta,
        "prioridad": prioridad,
        "ubicacion": ubicacion,
        "activa": True,
        "fechas_generadas": []
    }

    lista = cargar_periodicas()
    lista.insert(0, nueva_regla)
    guardar_periodicas(lista)

    creadas = sincronizar_tareas_periodicas(ahora, solo_desde_hoy_id=nueva_id)

    if frecuencia == "diaria":
        desc_frec = "todos los días"
    elif frecuencia == "mensual":
        desc_frec = f"el día {dia_mes} de cada mes"
    else:
        nombres = ", ".join([DIAS_SEMANA_ES[d] for d in nueva_regla["dias_semana"]])
        desc_frec = f"todas las semanas ({nombres})"

    confirmacion_base = f"Tarea periódica creada: '{titulo}' en {etiqueta}, {desc_frec} ({hora}). Se han añadido {creadas} instancias para lo que queda de esta semana."
    respuesta = aplicar_estilo_respuesta(texto_usuario, confirmacion_base, reglas)
    return {
        "accion": "tarea_periodica_guardada",
        "titulo_accion": f"Periódica · {titulo}",
        "respuesta": respuesta
    }


def ejecutar_tarea(texto_usuario, ahora, reglas):
    hoy_str = ahora.strftime("%Y-%m-%d")
    calendario_ref = generar_calendario_referencia(ahora)

    prompt_tarea = f"""Extrae los datos de la tarea del usuario y devuelve ÚNICAMENTE un objeto JSON válido.
Calendario de referencia para calcular fechas:
{calendario_ref}

Campos obligatorios:
- "titulo": resumen breve y accionable de la tarea (máximo 7 palabras)
- "etiqueta": elige SOLO UNA entre ["Gimnasio", "Trabajo", "Estudio", "Personal"]
- "prioridad": elige SOLO UNA entre ["alta", "media", "baja"]
- "fecha_limite": fecha en formato YYYY-MM-DD según el calendario (si no menciona día, usa "{hoy_str}")
- "hora": hora en formato HH:MM o "No especificada"
- "ubicacion": lugar físico mencionado o "No especificada"

JSON:"""

    try:
        raw = llamar_qwen([
            {"role": "system", "content": prompt_tarea},
            {"role": "user", "content": texto_usuario}
        ], temperatura=0.0, max_tokens=180)
        datos = extraer_json(raw)
    except Exception:
        datos = {}

    t = texto_usuario.lower()
    etiqueta = limpiar_opcion(datos.get("etiqueta"), ETIQUETAS_VALIDAS, "Personal")
    prioridad = limpiar_opcion(datos.get("prioridad"), PRIORIDADES_VALIDAS, "media").lower()
    if any(p in t for p in ["urgente", "sin falta", "prioridad alta", "muy importante"]):
        prioridad = "alta"

    fecha_limite = str(datos.get("fecha_limite") or hoy_str).strip()
    if "pasado mañana" in t or "pasado manana" in t:
        fecha_limite = (ahora + timedelta(days=2)).strftime("%Y-%m-%d")
    elif re.search(r"\bma[ñn]ana\b", t) and "por la mañana" not in t and "de la mañana" not in t:
        fecha_limite = (ahora + timedelta(days=1)).strftime("%Y-%m-%d")
    elif re.search(r"\bhoy\b", t):
        fecha_limite = hoy_str
    elif not re.match(r"^\d{4}-\d{2}-\d{2}$", fecha_limite):
        fecha_limite = hoy_str
    else:
        try:
            anio = int(fecha_limite[:4])
            if anio < ahora.year - 1 or anio > ahora.year + 2:
                fecha_limite = hoy_str
        except Exception:
            fecha_limite = hoy_str

    hora = extraer_hora_determinista(texto_usuario) or str(datos.get("hora") or "No especificada").strip()

    nueva_tarea = {
        "titulo": (datos.get("titulo") or texto_usuario).strip(),
        "estado": "pendiente",
        "prioridad": prioridad,
        "etiqueta": etiqueta,
        "fecha_limite": fecha_limite,
        "hora": hora,
        "ubicacion": str(datos.get("ubicacion") or "No especificada").strip()
    }

    r_pb = requests.post(f"{POCKETBASE_URL}/api/collections/tareas/records", json=nueva_tarea, timeout=5)
    r_pb.raise_for_status()

    confirmacion_base = f"Tarea guardada: '{nueva_tarea['titulo']}' en {etiqueta} para el {fecha_limite} ({hora})."
    respuesta = aplicar_estilo_respuesta(texto_usuario, confirmacion_base, reglas)
    return {"accion": "tarea_guardada", "respuesta": respuesta}


def ejecutar_diario(texto_diario, reglas):
    prompt_diario = """Analiza el apunte del usuario y devuelve ÚNICAMENTE un objeto JSON válido.

Campos obligatorios:
- "categoria": elige SOLO UNA entre ["Reflexión", "Proyecto", "Universidad", "Personal", "Idea"]
- "estado_animo": elige SOLO UNO entre ["Motivado", "Concentrado", "Tranquilo", "Cansado", "Agobiado", "Neutral"]
- "resumen_ia": resumen directo en una sola frase corta (máximo 10 palabras)

JSON:"""

    try:
        raw = llamar_qwen([
            {"role": "system", "content": prompt_diario},
            {"role": "user", "content": texto_diario}
        ], temperatura=0.1, max_tokens=150)
        datos = extraer_json(raw)
    except Exception:
        datos = {}

    categoria = limpiar_opcion(datos.get("categoria"), CATEGORIAS_DIARIO_VALIDAS, "Reflexión")
    animo = limpiar_opcion(datos.get("estado_animo"), ANIMOS_VALIDOS, "Neutral")
    resumen = limpiar_texto_respuesta(datos.get("resumen_ia") or texto_diario[:50])

    nueva_entrada = {
        "contenido": texto_diario,
        "resumen_ia": resumen,
        "categoria": categoria,
        "estado_animo": animo
    }

    r_pb = requests.post(f"{POCKETBASE_URL}/api/collections/diario/records", json=nueva_entrada, timeout=5)
    r_pb.raise_for_status()

    confirmacion_base = f"Recuerdo guardado en tu diario bajo la categoría {categoria}."
    respuesta = aplicar_estilo_respuesta(texto_diario, confirmacion_base, reglas)
    return {"accion": "diario_guardado", "respuesta": respuesta}


def configurar_notificacion_comando(texto_comando, ahora, reglas):
    calendario_ref = generar_calendario_referencia(ahora)
    prompt_notif = f"""Extrae los datos de esta notificación programada y devuelve ÚNICAMENTE un objeto JSON válido.
Calendario de referencia:
{calendario_ref}

Campos obligatorios:
- "titulo": título corto y específico de ESTA notificación (máximo 5 palabras, ej. "Beber agua", "Resumen del día", "Llamar al médico"). NO pongas "Resumen del día" si trata de otra cosa.
- "fecha": "Todos los días" si es diaria o recurrente, o una fecha exacta "dd/MM/YYYY" si es para un día concreto.
- "hora": hora en formato HH:MM (24h, ej. "08:00" o "18:30").

JSON:"""

    try:
        raw = llamar_qwen([
            {"role": "system", "content": prompt_notif},
            {"role": "user", "content": texto_comando}
        ], temperatura=0.0, max_tokens=140)
        datos = extraer_json(raw)
    except Exception:
        datos = {}

    hora_detectada = extraer_hora_determinista(texto_comando) or str(datos.get("hora") or "08:00").strip()
    if not re.match(r"^\d{2}:\d{2}$", hora_detectada):
        hora_detectada = "08:00"

    titulo_limpio = limpiar_texto_respuesta(datos.get("titulo") or "")
    if not titulo_limpio:
        titulo_limpio = texto_comando[:36].strip()

    fecha_detectada = str(datos.get("fecha") or "Todos los días").strip()
    if re.match(r"^\d{4}-\d{2}-\d{2}$", fecha_detectada):
        p = fecha_detectada.split("-")
        fecha_detectada = f"{p[2]}/{p[1]}/{p[0]}"

    lista = cargar_notificaciones()
    nueva_notif = {
        "id": f"notif_{int(datetime.now().timestamp())}",
        "titulo": titulo_limpio,
        "fecha": fecha_detectada,
        "hora": hora_detectada,
        "instruccion": texto_comando.strip(),
        "activa": True,
        "ultimo_envio_fecha": ""
    }
    lista.insert(0, nueva_notif)
    guardar_notificaciones(lista)

    confirmacion_base = f"Notificación '{titulo_limpio}' programada ({fecha_detectada} a las {hora_detectada}). Puedes ajustarla en el menú Notificaciones."
    respuesta = aplicar_estilo_respuesta(texto_comando, confirmacion_base, reglas)
    return {
        "accion": "notificacion_programada",
        "titulo_accion": f"Programada · {titulo_limpio}",
        "hora": hora_detectada,
        "respuesta": respuesta
    }


def generar_mensaje_notificacion(ahora, notif):
    sincronizar_tareas_periodicas(ahora)
    hoy_str = ahora.strftime("%Y-%m-%d")
    hoy_humano = ahora.strftime("%d/%m/%Y")
    reglas = obtener_memoria_activa()
    bloque_reglas = "\n".join([f"- {r}" for r in reglas]) if reglas else "Estilo directo y claro."

    tareas_hoy = []
    tareas_vencidas = []
    try:
        r_t = requests.get(f"{POCKETBASE_URL}/api/collections/tareas/records?perPage=200&sort=fecha_limite", timeout=5)
        if r_t.status_code == 200:
            for t in r_t.json().get("items", []):
                est = str(t.get("estado", "pendiente")).lower()
                if est in ["completada", "completado", "hecha"]:
                    continue
                f_lim = str(t.get("fecha_limite", "")).strip()[:10]
                item_txt = f"- {t.get('titulo')} | Etiqueta: {t.get('etiqueta', 'Personal')} | Prioridad: {t.get('prioridad', 'media')} | Hora: {t.get('hora', 'Sin hora')}"
                if f_lim == hoy_str:
                    tareas_hoy.append(item_txt)
                elif re.match(r"^\d{4}-\d{2}-\d{2}$", f_lim) and f_lim < hoy_str:
                    tareas_vencidas.append(f"{item_txt} (Vencida el {f_lim})")
    except Exception:
        pass

    bloque_hoy = "\n".join(tareas_hoy) if tareas_hoy else "No tienes tareas programadas específicamente para hoy."
    bloque_vencidas = "\n".join(tareas_vencidas) if tareas_vencidas else "Ninguna tarea atrasada."

    titulo_n = notif.get("titulo", "Notificación")
    instruccion_n = notif.get("instruccion", titulo_n)

    prompt_notif = f"""Eres el asistente personal del usuario. Hoy es {hoy_humano}.
Debes enviar ahora esta notificación programada:
- Título: "{titulo_n}"
- Instrucción exacta del usuario: "{instruccion_n}"

REGLAS DE ESTILO DEL USUARIO:
{bloque_reglas}

TAREAS PARA HOY ({hoy_humano}):
{bloque_hoy}

TAREAS PENDIENTES DE DÍAS ANTERIORES:
{bloque_vencidas}

Reglas:
- Si la instrucción pide las tareas o el resumen del día, lístalas con guiones (-) indicando hora y etiqueta, y menciona las atrasadas si existen.
- Si la instrucción es un recordatorio concreto de otro tema, céntrate directamente en esa instrucción sin soltar listas de tareas que no ha pedido.
- Aplica siempre las reglas de estilo del usuario.
- Prohibido usar asteriscos (**)."""

    try:
        texto_ia = llamar_qwen([
            {"role": "system", "content": prompt_notif},
            {"role": "user", "content": f"Envía ahora la notificación: {titulo_n}"}
        ], temperatura=0.25, max_tokens=280)
        return limpiar_texto_respuesta(texto_ia)
    except Exception:
        return limpiar_texto_respuesta(f"{titulo_n}: {instruccion_n}")


def ejecutar_consulta(texto_usuario, ahora, reglas):
    sincronizar_tareas_periodicas(ahora)
    calendario_ref = generar_calendario_referencia(ahora)

    tareas_db = []
    diario_db = []
    try:
        r_t = requests.get(f"{POCKETBASE_URL}/api/collections/tareas/records?perPage=50&sort=-created", timeout=5)
        if r_t.status_code == 200:
            tareas_db = r_t.json().get("items", [])
    except Exception:
        pass

    try:
        r_d = requests.get(f"{POCKETBASE_URL}/api/collections/diario/records?perPage=25&sort=-created", timeout=5)
        if r_d.status_code == 200:
            diario_db = r_d.json().get("items", [])
    except Exception:
        pass

    bloque_reglas = "\n".join([f"- {r}" for r in reglas]) if reglas else "Ninguna regla activa registrada."

    resumen_t = "\n".join([
        f"- [{t.get('estado', 'pendiente')}] ({t.get('etiqueta', 'Personal')}) {t.get('titulo')} | Fecha: {t.get('fecha_limite')} | Hora: {t.get('hora', 'No especificada')}"
        for t in tareas_db
    ]) or "Sin tareas registradas."

    resumen_d = "\n".join([
        f"- ({d.get('created', '')[:10]} | {d.get('categoria', 'Reflexión')}) {d.get('contenido')}"
        for d in diario_db
    ]) or "Sin entradas en el diario."

    prompt_rag = f"""Eres el asistente personal privado del usuario.

CALENDARIO DE REFERENCIA:
{calendario_ref}

1. PREFERENCIAS Y REGLAS ACTIVAS DEL USUARIO (Aplícalas estrictamente en tu tono y forma de hablar):
{bloque_reglas}

2. TAREAS REGISTRADAS:
{resumen_t}

3. ENTRADAS DEL DIARIO:
{resumen_d}

REGLAS ESTRICTAS DE RESPUESTA:
- Si el usuario solo saluda (ej. "hola"), devuélvele el saludo brevemente aplicando sus reglas de estilo sin listar tareas ni datos que no haya pedido.
- Responde DIRECTAMENTE a lo que pregunta el usuario.
- NO menciones cuántas tareas o entradas del diario tiene en total a menos que pregunte por la cantidad.
- Prohibido usar asteriscos (**) o formato markdown."""

    try:
        respuesta = llamar_qwen([
            {"role": "system", "content": prompt_rag},
            {"role": "user", "content": texto_usuario}
        ], temperatura=0.25, max_tokens=280)
        return {"accion": "consulta", "respuesta": limpiar_texto_respuesta(respuesta)}
    except Exception as e:
        return {"accion": "error", "respuesta": f"No pude consultar el modelo local: {str(e)}"}


# ==========================================
# ENDPOINTS REST
# ==========================================
@app.route("/api/health", methods=["GET"])
def health():
    return jsonify({"status": "ok", "version": "v5.2_full_fix"}), 200


@app.route("/api/notificaciones", methods=["GET"])
def listar_notificaciones():
    return jsonify(cargar_notificaciones()), 200


@app.route("/api/notificaciones", methods=["POST"])
def crear_notificacion():
    try:
        datos = request.get_json(force=True)
        hora = str(datos.get("hora") or "08:00").strip()
        fecha = str(datos.get("fecha") or "Todos los días").strip()
        titulo = str(datos.get("titulo") or f"Notificación {hora}").strip()
        instruccion = str(datos.get("instruccion") or titulo).strip()
        activa = bool(datos.get("activa", True))

        lista = cargar_notificaciones()
        nueva = {
            "id": f"notif_{int(datetime.now().timestamp())}",
            "titulo": titulo,
            "fecha": fecha,
            "hora": hora,
            "instruccion": instruccion,
            "activa": activa,
            "ultimo_envio_fecha": ""
        }
        lista.insert(0, nueva)
        guardar_notificaciones(lista)
        return jsonify(nueva), 201
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/notificaciones/<notif_id>", methods=["PATCH"])
def actualizar_notificacion(notif_id):
    try:
        datos = request.get_json(force=True)
        lista = cargar_notificaciones()
        for item in lista:
            if item.get("id") == notif_id:
                for campo in ["titulo", "fecha", "hora", "instruccion", "activa"]:
                    if campo in datos:
                        item[campo] = datos[campo]
                if "hora" in datos or "fecha" in datos:
                    item["ultimo_envio_fecha"] = ""
                guardar_notificaciones(lista)
                return jsonify(item), 200
        return jsonify({"error": "No encontrada"}), 404
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/notificaciones/<notif_id>", methods=["DELETE"])
def eliminar_notificacion(notif_id):
    try:
        lista = cargar_notificaciones()
        nueva_lista = [n for n in lista if n.get("id") != notif_id]
        guardar_notificaciones(nueva_lista)
        return jsonify({"deleted": True}), 200
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/ejecutar_notificacion/<notif_id>", methods=["GET"])
def ejecutar_notificacion_por_id(notif_id):
    ahora = datetime.now()
    hoy_str = ahora.strftime("%Y-%m-%d")
    lista = cargar_notificaciones()

    for item in lista:
        if item.get("id") == notif_id:
            mensaje = generar_mensaje_notificacion(ahora, item)
            item["ultimo_envio_fecha"] = hoy_str
            guardar_notificaciones(lista)
            return jsonify({
                "hay_notificacion": True,
                "id": item.get("id"),
                "titulo": item.get("titulo", "Notificación"),
                "hora": item.get("hora", ""),
                "accion": "notificacion_programada_msg",
                "respuesta": mensaje
            }), 200

    return jsonify({"hay_notificacion": False}), 404


@app.route("/api/aviso_tarea", methods=["POST"])
def generar_aviso_tarea_15min():
    try:
        datos = request.get_json(force=True)
        titulo = str(datos.get("titulo") or "Tarea pendiente").strip()
        hora = str(datos.get("hora") or "").strip()
        etiqueta = str(datos.get("etiqueta") or "Personal").strip()
        reglas = obtener_memoria_activa()

        base = f"En 15 minutos tienes la tarea '{titulo}' ({etiqueta}) programada a las {hora}."
        mensaje = aplicar_estilo_respuesta(
            f"Avísame de mi tarea {titulo} a las {hora}",
            base,
            reglas
        )
        return jsonify({
            "titulo": f"En 15 min: {titulo}",
            "respuesta": mensaje
        }), 200
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/notificacion_pendiente", methods=["GET"])
def verificar_notificacion_pendiente():
    ahora = datetime.now()
    hoy_str = ahora.strftime("%Y-%m-%d")
    hoy_dmy = ahora.strftime("%d/%m/%Y")
    hora_actual = ahora.strftime("%H:%M")
    forzar = request.args.get("forzar", "0") == "1"
    notif_id_forzada = request.args.get("id", "")

    lista = cargar_notificaciones()

    for item in lista:
        if forzar and notif_id_forzada and item.get("id") != notif_id_forzada:
            continue

        if not forzar and not item.get("activa", True):
            continue

        fecha_prog = str(item.get("fecha", "Todos los días")).strip()
        hora_prog = str(item.get("hora", "08:00")).strip()
        ultimo_envio = str(item.get("ultimo_envio_fecha", "")).strip()

        es_hoy = (
            fecha_prog.lower() in ["todos los días", "todos los dias"]
            or fecha_prog == hoy_str
            or fecha_prog == hoy_dmy
        )

        if forzar or (es_hoy and hora_actual >= hora_prog and ultimo_envio != hoy_str):
            mensaje = generar_mensaje_notificacion(ahora, item)
            item["ultimo_envio_fecha"] = hoy_str
            guardar_notificaciones(lista)
            return jsonify({
                "hay_notificacion": True,
                "id": item.get("id"),
                "titulo": item.get("titulo", "Notificación"),
                "hora": hora_prog,
                "accion": "notificacion_programada_msg",
                "respuesta": mensaje
            }), 200

    return jsonify({"hay_notificacion": False}), 200


@app.route("/api/tareas_periodicas", methods=["GET"])
def listar_tareas_periodicas():
    sincronizar_tareas_periodicas(datetime.now())
    return jsonify(cargar_periodicas()), 200


@app.route("/api/tareas_periodicas", methods=["POST"])
def crear_tarea_periodica_api():
    try:
        datos = request.get_json(force=True)
        ahora = datetime.now()
        nueva_id = f"per_{int(ahora.timestamp())}"
        frecuencia = str(datos.get("frecuencia") or "semanal").lower().strip()
        if frecuencia not in ["diaria", "semanal", "mensual"]:
            frecuencia = "semanal"

        dias_semana = datos.get("dias_semana", [])
        if not isinstance(dias_semana, list):
            dias_semana = []
        dias_semana = sorted(list(set([int(d) for d in dias_semana if str(d).isdigit() and 0 <= int(d) <= 6])))
        if frecuencia == "semanal" and not dias_semana:
            dias_semana = [0]

        try:
            dia_mes = int(datos.get("dia_mes", 1))
        except Exception:
            dia_mes = 1
        dia_mes = max(1, min(31, dia_mes))

        nueva = {
            "id": nueva_id,
            "titulo": str(datos.get("titulo") or "Tarea periódica").strip(),
            "frecuencia": frecuencia,
            "dias_semana": dias_semana,
            "dia_mes": dia_mes,
            "hora": str(datos.get("hora") or "No especificada").strip(),
            "etiqueta": limpiar_opcion(datos.get("etiqueta"), ETIQUETAS_VALIDAS, "Personal"),
            "prioridad": limpiar_opcion(datos.get("prioridad"), PRIORIDADES_VALIDAS, "media").lower(),
            "ubicacion": str(datos.get("ubicacion") or "No especificada").strip(),
            "activa": bool(datos.get("activa", True)),
            "fechas_generadas": []
        }

        lista = cargar_periodicas()
        lista.insert(0, nueva)
        guardar_periodicas(lista)
        sincronizar_tareas_periodicas(ahora, solo_desde_hoy_id=nueva_id)
        return jsonify(nueva), 201
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/tareas_periodicas/<per_id>", methods=["PATCH"])
def actualizar_tarea_periodica_api(per_id):
    try:
        datos = request.get_json(force=True)
        lista = cargar_periodicas()
        for item in lista:
            if item.get("id") == per_id:
                for campo in ["titulo", "frecuencia", "dias_semana", "dia_mes", "hora", "etiqueta", "prioridad", "ubicacion", "activa"]:
                    if campo in datos:
                        item[campo] = datos[campo]
                guardar_periodicas(lista)
                sincronizar_tareas_periodicas(datetime.now(), solo_desde_hoy_id=per_id)
                return jsonify(item), 200
        return jsonify({"error": "No encontrada"}), 404
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/tareas_periodicas/<per_id>", methods=["DELETE"])
def eliminar_tarea_periodica_api(per_id):
    try:
        lista = cargar_periodicas()
        nueva = [x for x in lista if x.get("id") != per_id]
        guardar_periodicas(nueva)
        return jsonify({"deleted": True}), 200
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/tareas", methods=["GET"])
def listar_tareas():
    sincronizar_tareas_periodicas(datetime.now())
    try:
        r = requests.get(f"{POCKETBASE_URL}/api/collections/tareas/records?sort=-created&perPage=200", timeout=5)
        if r.status_code == 200:
            return jsonify(r.json().get("items", [])), 200
    except Exception:
        pass
    return jsonify([]), 200


@app.route("/api/tareas/<tarea_id>", methods=["PATCH"])
def actualizar_tarea(tarea_id):
    try:
        datos = request.get_json(force=True)
        r = requests.patch(f"{POCKETBASE_URL}/api/collections/tareas/records/{tarea_id}", json=datos, timeout=5)
        return jsonify(r.json()), r.status_code
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/tareas/<tarea_id>", methods=["DELETE"])
def eliminar_tarea(tarea_id):
    try:
        r = requests.delete(f"{POCKETBASE_URL}/api/collections/tareas/records/{tarea_id}", timeout=5)
        if r.status_code in [200, 204]:
            return jsonify({"deleted": True}), 200
        return jsonify({"error": r.text}), r.status_code
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/diario", methods=["GET"])
def listar_diario():
    try:
        r = requests.get(f"{POCKETBASE_URL}/api/collections/diario/records?sort=-created&perPage=100", timeout=5)
        if r.status_code == 200:
            return jsonify(r.json().get("items", [])), 200
    except Exception:
        pass
    return jsonify([]), 200


@app.route("/api/diario/<diario_id>", methods=["PATCH"])
def actualizar_diario(diario_id):
    try:
        datos = request.get_json(force=True)
        r = requests.patch(f"{POCKETBASE_URL}/api/collections/diario/records/{diario_id}", json=datos, timeout=5)
        return jsonify(r.json()), r.status_code
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/diario/<diario_id>", methods=["DELETE"])
def eliminar_diario(diario_id):
    try:
        r = requests.delete(f"{POCKETBASE_URL}/api/collections/diario/records/{diario_id}", timeout=5)
        if r.status_code in [200, 204]:
            return jsonify({"deleted": True}), 200
        return jsonify({"error": r.text}), r.status_code
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/memoria", methods=["GET"])
def listar_memoria():
    try:
        r = requests.get(f"{POCKETBASE_URL}/api/collections/memoria/records?sort=-created&perPage=100", timeout=5)
        if r.status_code == 200:
            items = r.json().get("items", [])
            for item in items:
                if not item.get("contenido") and item.get("regla"):
                    item["contenido"] = item["regla"]
                if "activa" not in item:
                    item["activa"] = True
            return jsonify(items), 200
    except Exception:
        pass
    return jsonify([]), 200


@app.route("/api/memoria", methods=["POST"])
def crear_memoria():
    try:
        datos = request.get_json(force=True)
        texto = (datos.get("contenido") or datos.get("regla") or "").strip()
        cat = datos.get("categoria", "Estilo").strip()
        activa = datos.get("activa", True)

        r = requests.post(
            f"{POCKETBASE_URL}/api/collections/memoria/records",
            json={"categoria": cat, "contenido": texto, "activa": activa},
            timeout=5
        )
        return jsonify(r.json()), r.status_code
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/memoria/<memoria_id>", methods=["PATCH"])
def actualizar_memoria(memoria_id):
    try:
        datos = request.get_json(force=True)
        r = requests.patch(f"{POCKETBASE_URL}/api/collections/memoria/records/{memoria_id}", json=datos, timeout=5)
        return jsonify(r.json()), r.status_code
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/memoria/<memoria_id>", methods=["DELETE"])
def eliminar_memoria(memoria_id):
    try:
        r = requests.delete(f"{POCKETBASE_URL}/api/collections/memoria/records/{memoria_id}", timeout=5)
        if r.status_code in [200, 204]:
            return jsonify({"deleted": True}), 200
        return jsonify({"error": r.text}), r.status_code
    except Exception as e:
        return jsonify({"error": str(e)}), 500


@app.route("/api/mensaje", methods=["POST"])
def procesar_mensaje():
    datos = request.get_json(force=True)
    texto_usuario = datos.get("texto", "").strip()
    if not texto_usuario:
        return jsonify({"accion": "error", "respuesta": "El mensaje está vacío."}), 200

    ahora = datetime.now()
    reglas = obtener_memoria_activa()
    texto_lower = texto_usuario.lower()

    try:
        if texto_lower.startswith("/recordar"):
            contenido_diario = re.sub(r"^/recordar\s*", "", texto_usuario, flags=re.IGNORECASE).strip()
            if not contenido_diario:
                return jsonify({
                    "accion": "consulta",
                    "respuesta": "Escribe el pensamiento o nota después de /recordar para guardarlo en tu diario."
                }), 200
            resultado = ejecutar_diario(contenido_diario, reglas)
            return jsonify(resultado), 200

        if texto_lower.startswith("/notificacion") or texto_lower.startswith("/notificación"):
            instruccion = re.sub(r"^/notificaci[oó]n\s*", "", texto_usuario, flags=re.IGNORECASE).strip()
            if not instruccion:
                return jsonify({
                    "accion": "consulta",
                    "respuesta": "Escribe después de /notificacion a qué hora y qué quieres recibir (ejemplo: /notificacion Todos los días a las 08:00 dime mis tareas de hoy)."
                }), 200
            resultado = configurar_notificacion_comando(instruccion, ahora, reglas)
            return jsonify(resultado), 200

        intencion = clasificar_intencion(texto_usuario)
        if intencion == "TAREA_PERIODICA":
            resultado = ejecutar_tarea_periodica(texto_usuario, ahora, reglas)
        elif intencion == "TAREA":
            resultado = ejecutar_tarea(texto_usuario, ahora, reglas)
        else:
            resultado = ejecutar_consulta(texto_usuario, ahora, reglas)

        return jsonify(resultado), 200
    except Exception as e:
        return jsonify({"accion": "error", "respuesta": f"Error en servidor local: {str(e)}"}), 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)