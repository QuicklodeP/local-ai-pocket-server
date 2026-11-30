<div align="center">

# 📱🧠 Local AI Pocket Server

**Turn any old Android smartphone into a 24/7 private AI server, task manager, and personal journal — zero cloud, zero API costs.**

[![Android](https://img.shields.io/badge/Server-Any%20Android%20(Termux)-3DDC84?style=flat-square&logo=android&logoColor=white)](#hardware-requirements)
[![LLM](https://img.shields.io/badge/AI%20Engine-llama.cpp%20%7C%20Qwen%202.5-FF6F00?style=flat-square)](#architecture)
[![Database](https://img.shields.io/badge/Database-PocketBase%20(SQLite)-B8DBE4?style=flat-square)](#architecture)
[![App](https://img.shields.io/badge/Client-Flutter%20(Nothing%20OS%203.0%20UI)-02569B?style=flat-square&logo=flutter&logoColor=white)](#architecture)
[![VPN](https://img.shields.io/badge/Network-Tailscale%20P2P-242424?style=flat-square&logo=tailscale&logoColor=white)](#architecture)

[**🇬🇧 Read in English**](#-english) • [**🇪🇸 Leer en Español**](#-español)

</div>

---

## 🇬🇧 English

### 💡 Why This Project?
Most people have an old smartphone sitting in a drawer—and at the same time, pay monthly subscriptions or send their most personal thoughts and schedules to third-party cloud AIs.

**Local AI Pocket Server** turns **any spare Android phone** (originally built and tested on a *Nothing Phone (1)*, compatible with any ARM64 Android device with 6GB–8GB+ RAM) into a silent, low-power, always-on personal AI server. Connected via **Tailscale** to a custom **Flutter** mobile app, it acts as your unified second brain: an AI assistant, smart task manager, recurring habit tracker, and private journal—100% owned by you.

---

### ✨ Key Features

* **100% Local & Private Inference:** Runs quantized open-source LLMs (such as **Qwen 2.5 3B**, **Gemma 2 2B**, or **Llama 3.2 3B**) directly on the phone's CPU via `llama.cpp`. Your thoughts never leave your hardware.
* **Works on Any Android Device:** No root required. Everything runs cleanly inside **Termux** with background wake-lock optimization.
* **Smart Intent Routing & RAG:** A lightweight **Flask** middleware classifies natural language into one-off tasks, recurring routines, journal reflections, scheduled notifications, or contextual queries over your own database.
* **Persistent AI Memory:** Define custom rules and behavioral preferences (e.g., *"Always answer concisely"*, *"Prioritize workouts at 19:00"*) that are dynamically injected into the LLM system prompt.
* **Embedded SQL Database + Web Admin UI:** Powered by **PocketBase** (single Go binary over SQLite using <30 MB RAM), complete with a visual web dashboard to inspect or edit your data anytime.
* **Access Anywhere via Tailscale:** Seamless dual-network switching between local Wi-Fi (`192.168.x.x`) and an encrypted peer-to-peer **Tailscale** VPN (`100.x.x.x`)—no router port-forwarding needed.
* **Nothing OS 3.0 Inspired Flutter App:** Clean dark-mode mobile client featuring 3 core workspaces (**AI Chat**, **Tasks & Progress Dashboard**, and **Journal**), swipe gestures, recurring tasks, and local notifications.

---

### 🏗️ System Architecture

```text
┌────────────────────────────────────┐          ┌──────────────────────────────────────────────────┐
│      DAILY PHONE (Flutter App)     │          │        OLD ANDROID PHONE (24/7 Server)           │
│                                    │          │                                                  │
│  • AI Chat & Persistent Memory     │  Wi-Fi   │  ┌────────────────────────────────────────────┐  │
│  • Tasks, Habits & Analytics       │ ═══════► │  │  Flask API Middleware (:5000)              │  │
│  • Personal Journal                │    or    │  │  • Intent Router & Date/Time Parser        │  │
│                                    │Tailscale │  │  • Recurring Tasks & Notification Engine   │  │
└────────────────────────────────────┘  (P2P)   │  └──────────────┬─────────────────┬───────────┘  │
                                                │                 │                 │              │
                                                │                 ▼                 ▼              │
                                                │  ┌─────────────────────┐  ┌───────────────────┐  │
                                                │  │ llama.cpp (:8080)   │  │ PocketBase (:8090)│  │
                                                │  │ Qwen 2.5 3B (GGUF)  │  │ SQLite + Admin UI │  │
                                                │  └─────────────────────┘  └───────────────────┘  │
                                                └──────────────────────────────────────────────────┘
```

---

### 📱 Hardware Compatibility
While developed on a **Nothing Phone (1)** (Snapdragon 778G+ / 8 GB RAM), this setup works on **virtually any Android smartphone or tablet** from the last 5–6 years:

| Device Tier | RAM | Recommended Quantized Model (GGUF) | Expected Speed |
| :--- | :--- | :--- | :--- |
| **Budget / Older Android** | 6 GB | `Qwen 2.5 1.5B Instruct (Q4_K_M)` or `Llama 3.2 1B` | ~20–30 tokens/s |
| **Mid-Range Android** *(Tested)* | 8 GB | `Qwen 2.5 3B Instruct (Q4_K_M)` or `Gemma 2 2B` | ~10–18 tokens/s |
| **Flagship Android** | 12 GB+ | `Phi-4 Mini (3.8B)` or `Qwen 2.5 3B (Q6_K)` | ~15–25 tokens/s |

> **Battery Tip:** Enable your phone's built-in charging limiter (e.g., stop charging at 80%) and disable battery optimization for Termux and Tailscale so the server runs safely 24/7.

---

### 📸 App Preview

> *Add 2–3 screenshots of your Flutter app inside a `docs/` folder and link them here:*
>
> `![AI Chat](docs/screenshot_chat.png)` | `![Tasks Dashboard](docs/screenshot_tasks.png)` | `![Journal](docs/screenshot_journal.png)`

---

### 🚀 Quick Start Guide

#### 1. Prepare the Android Server (Termux)
1. Install **Termux** from [F-Droid](https://f-droid.org/) (do not use the outdated Google Play version) and **Tailscale** from Google Play on both phones.
2. Update Termux and install build dependencies:
   ```bash
   pkg update && pkg upgrade -y
   pkg install git cmake clang python wget unzip -y
   termux-wake-lock
   ```
3. Compile `llama.cpp` for ARM64:
   ```bash
   git clone https://github.com/ggerganov/llama.cpp
   cd llama.cpp
   cmake -B build -DLLAMA_NATIVE=ON
   cmake --build build --config Release -j4
   ```
4. Download a quantized GGUF model (e.g., Qwen 2.5 3B):
   ```bash
   mkdir -p ~/modelos && cd ~/modelos
   curl -L -o qwen2.5-3b-instruct-q4_k_m.gguf \
     https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf
   ```
5. Download **PocketBase** (`linux_arm64`) inside `~/servidor_datos`, start it once with `./pocketbase serve --http=0.0.0.0:8090`, open `http://<PHONE_IP>:8090/_/` in your browser, create your admin account, and import `server/pb_schema.json` under **Settings → Import collections**.
6. Copy the contents of `server/` into `~/servidor_datos/`, install Python dependencies, and launch all services:
   ```bash
   cd ~/servidor_datos
   pip install -r requirements.txt
   export LLAMA_API_KEY="YOUR_SECURE_LOCAL_KEY"
   chmod +x arrancar.sh
   ./arrancar.sh
   ```

#### 2. Configure & Build the Flutter Client (`app/`)
1. Navigate to `app/lib/` and copy `config.example.dart` to `config.dart`.
2. Set your server phone's **Tailscale IP** (`100.x.x.x`) and **Local Wi-Fi IP** (`192.168.x.x`).
3. Build or run the app on your daily phone:
   ```bash
   cd app
   flutter pub get
   flutter build apk --release
   ```

---

### 💬 Built-in Chat Commands
* **Natural Tasks:** *"Tomorrow at 18:00 review robotics lab report"* → Automatically extracts title, date, time, tag (`Estudio`), and priority.
* **Recurring Habits:** *"Every Monday and Wednesday train back at 19:00"* → Creates a weekly rule and populates your task list automatically.
* **Personal Journal:** `/recordar Feeling super focused today after deploying the local server` → Saves to your journal with AI mood & category tagging.
* **Scheduled Alerts:** `/notificacion Every day at 08:00 tell me my tasks for today` → Triggers a tailored AI briefing at the scheduled time.
* **Contextual Queries:** *"What tasks do I have pending this week?"* → Queries PocketBase and answers using your active memory rules.

---
---

## 🇪🇸 Español

### 💡 ¿Por qué este proyecto?
Casi todos tenemos algún móvil antiguo guardado en un cajón y, al mismo tiempo, pagamos suscripciones mensuales o enviamos nuestros pensamientos más personales y nuestra agenda a inteligencias artificiales en la nube.

**Local AI Pocket Server** convierte **cualquier smartphone Android antiguo** (desarrollado y probado en un *Nothing Phone (1)*, pero compatible con cualquier móvil Android ARM64 con 6 GB–8 GB o más de RAM) en un servidor personal de IA silencioso, de bajo consumo y disponible 24/7. Conectado mediante **Tailscale** a una app nativa en **Flutter**, funciona como tu segundo cerebro unificado: asistente IA, gestor de tareas, hábitos periódicos y diario personal 100% bajo tu control.

---

### ✨ Características Principales

* **Inferencia 100% Local y Privada:** Ejecuta modelos open-source cuantizados (como **Qwen 2.5 3B**, **Gemma 2 2B** o **Llama 3.2 3B**) directamente en la CPU del teléfono mediante `llama.cpp`. Tus datos nunca salen de tus dispositivos.
* **Compatible con cualquier móvil Android:** No requiere root. Todo corre limpiamente dentro de **Termux** con bloqueo de suspensión (`wake-lock`).
* **Enrutamiento Inteligente de Intenciones y RAG:** Una API ligera en **Flask** clasifica cada mensaje en lenguaje natural como tarea puntual, tarea periódica, entrada de diario, notificación programada o consulta contextual sobre tu base de datos.
* **Memoria Persistente de la IA:** Añade reglas de comportamiento y preferencias personales (ej. *"Respóndeme siempre de forma directa"*, *"Prioriza los entrenamientos a las 19:00"*) que se inyectan dinámicamente en cada respuesta del modelo.
* **Base de Datos SQL Embebida + Panel Web:** Impulsado por **PocketBase** (un único binario en Go sobre SQLite que consume menos de 30 MB de RAM), con interfaz web visual para consultar o editar tus tablas en cualquier momento.
* **Acceso desde cualquier lugar con Tailscale:** Cambio automático entre tu red Wi-Fi local (`192.168.x.x`) y una red privada cifrada punto a punto con **Tailscale** (`100.x.x.x`), sin abrir puertos en el router.
* **App en Flutter inspirada en Nothing OS 3.0:** Interfaz oscura minimalista dividida en 3 espacios (**Chat IA**, **Objetivos y Tareas** con gráficas de cumplimiento y **Diario**), con gestos de deslizar, tareas periódicas y notificaciones programadas.

---

### 🏗️ Arquitectura del Sistema

```text
┌────────────────────────────────────┐          ┌──────────────────────────────────────────────────┐
│     MÓVIL DIARIO (App Flutter)     │          │      MÓVIL ANDROID ANTIGUO (Servidor 24/7)       │
│                                    │          │                                                  │
│  • Chat IA y Memoria Persistente   │  Wi-Fi   │  ┌────────────────────────────────────────────┐  │
│  • Tareas, Hábitos y Estadísticas  │ ═══════► │  │  API Middleware Flask (:5000)              │  │
│  • Diario Personal                 │    o     │  │  • Router de Intenciones y Fechas/Horas    │  │
│                                    │Tailscale │  │  • Motor de Tareas Periódicas y Alertas    │  │
└────────────────────────────────────┘  (P2P)   │  └──────────────┬─────────────────┬───────────┘  │
                                                │                 │                 │              │
                                                │                 ▼                 ▼              │
                                                │  ┌─────────────────────┐  ┌───────────────────┐  │
                                                │  │ llama.cpp (:8080)   │  │ PocketBase (:8090)│  │
                                                │  │ Qwen 2.5 3B (GGUF)  │  │ SQLite + Panel Web│  │
                                                │  └─────────────────────┘  └───────────────────┘  │
                                                └──────────────────────────────────────────────────┘
```

---

### 📱 Compatibilidad de Hardware
Aunque se ha desarrollado sobre un **Nothing Phone (1)** (Snapdragon 778G+ / 8 GB RAM), esta arquitectura funciona en **prácticamente cualquier smartphone o tablet Android** de los últimos 5–6 años:

| Gama del Dispositivo | Memoria RAM | Modelo Cuantizado Recomendado (GGUF) | Velocidad Estimada |
| :--- | :--- | :--- | :--- |
| **Android Básico / Antiguo** | 6 GB | `Qwen 2.5 1.5B Instruct (Q4_K_M)` o `Llama 3.2 1B` | ~20–30 tokens/s |
| **Android Gama Media** *(Probado)* | 8 GB | `Qwen 2.5 3B Instruct (Q4_K_M)` o `Gemma 2 2B` | ~10–18 tokens/s |
| **Android Gama Alta** | 12 GB+ | `Phi-4 Mini (3.8B)` o `Qwen 2.5 3B (Q6_K)` | ~15–25 tokens/s |

> **Consejo de batería:** Activa el limitador de carga de tu móvil (ej. detener carga al 80%) y desactiva la optimización de batería para Termux y Tailscale para mantener el servidor encendido 24/7 sin degradar la batería.

---

### 📸 Capturas de la App

> *Crea una carpeta `docs/` en la raíz, sube 2 o 3 capturas de pantalla de tu app y enlázalas aquí:*
>
> `![Chat IA](docs/screenshot_chat.png)` | `![Panel de Tareas](docs/screenshot_tasks.png)` | `![Diario](docs/screenshot_journal.png)`

---

### 🚀 Guía Rápida de Instalación

#### 1. Preparar el Servidor Android (Termux)
1. Instala **Termux** desde [F-Droid](https://f-droid.org/) (no uses la versión desactualizada de Google Play) y **Tailscale** desde Google Play en ambos teléfonos.
2. Actualiza Termux e instala las herramientas de compilación:
   ```bash
   pkg update && pkg upgrade -y
   pkg install git cmake clang python wget unzip -y
   termux-wake-lock
   ```
3. Compila `llama.cpp` optimizado para ARM64:
   ```bash
   git clone https://github.com/ggerganov/llama.cpp
   cd llama.cpp
   cmake -B build -DLLAMA_NATIVE=ON
   cmake --build build --config Release -j4
   ```
4. Descarga un modelo cuantizado en formato GGUF (por ejemplo, Qwen 2.5 3B):
   ```bash
   mkdir -p ~/modelos && cd ~/modelos
   curl -L -o qwen2.5-3b-instruct-q4_k_m.gguf \
     https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf
   ```
5. Descarga **PocketBase** (`linux_arm64`) en `~/servidor_datos`, arráncalo una primera vez con `./pocketbase serve --http=0.0.0.0:8090`, entra desde tu navegador a `http://<IP_DEL_MOVIL>:8090/_/`, crea tu cuenta de administrador e importa el esquema `server/pb_schema.json` en **Settings → Import collections**.
6. Copia los archivos de `server/` dentro de `~/servidor_datos/`, instala las dependencias de Python y arranca los tres servicios en segundo plano:
   ```bash
   cd ~/servidor_datos
   pip install -r requirements.txt
   export LLAMA_API_KEY="TU_CLAVE_SEGURA_LOCAL"
   chmod +x arrancar.sh
   ./arrancar.sh
   ```

#### 2. Configurar y Compilar la App en Flutter (`app/`)
1. Entra en `app/lib/` y copia `config.example.dart` como `config.dart`.
2. Rellena la **IP de Tailscale** (`100.x.x.x`) y la **IP Wi-Fi local** (`192.168.x.x`) de tu móvil servidor.
3. Compila e instala la APK en tu móvil de uso diario:
   ```bash
   cd app
   flutter pub get
   flutter build apk --release
   ```

---

### 💬 Comandos y Uso en el Chat
* **Tareas en lenguaje natural:** *"Mañana a las 18:00 revisar práctica de robótica"* → Extrae automáticamente título, fecha, hora, etiqueta (`Estudio`) y prioridad.
* **Tareas periódicas:** *"Todos los lunes y miércoles entrenar espalda a las 19:00"* → Crea una regla semanal y genera las tareas automáticamente.
* **Diario personal:** `/recordar Hoy he dejado funcionando mi propio servidor de IA local` → Guarda la reflexión etiquetando categoría y estado de ánimo.
* **Notificaciones programadas:** `/notificacion Todos los días a las 08:00 dime mis tareas de hoy` → Envía un resumen generado por la IA a la hora indicada.
* **Consultas contextuales:** *"¿Qué tareas tengo pendientes esta semana?"* → Consulta PocketBase y responde aplicando tus reglas de memoria activa.