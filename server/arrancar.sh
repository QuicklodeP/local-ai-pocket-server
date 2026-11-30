#!/data/data/com.termux/files/usr/bin/bash

termux-wake-lock

echo "Iniciando PocketBase en el puerto 8090..."
cd ~/servidor_datos
nohup ./pocketbase serve --http=0.0.0.0:8090 > ~/servidor_datos/pocketbase.log 2>&1 &

echo "Iniciando llama-server (Qwen 2.5 3B) en el puerto 8080..."
cd ~/llama.cpp
nohup ./build/bin/llama-server \
  -m ~/modelos/qwen2.5-3b-instruct-q4_k_m.gguf \
  -c 4096 \
  -t 4 \
  --host 0.0.0.0 \
  --port 8080 \
  --api-key "TU_CLAVE_SEGURA_AQUI" > ~/llama.cpp/llama-server.log 2>&1 &

echo "Iniciando API Flask en el puerto 5000..."
cd ~/servidor_datos
nohup python ~/servidor_datos/api.py > ~/servidor_datos/api.log 2>&1 &