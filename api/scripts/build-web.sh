#!/usr/bin/env bash
# Compila la web de Flutter en app/build/web, que el Worker sirve como ficheros estáticos.
# Usa el flutter del sistema; si no hay (p. ej. en Cloudflare Workers Builds), descarga el estable.
# La API queda en el mismo dominio (/api), así que no hace falta API_URL.
set -euo pipefail
cd "$(dirname "$0")/../../app"
if command -v flutter >/dev/null 2>&1; then
  FLUTTER=flutter
else
  if [ ! -d .flutter-sdk ]; then
    git clone https://github.com/flutter/flutter.git -b stable --depth 1 .flutter-sdk
  fi
  FLUTTER=.flutter-sdk/bin/flutter
  "$FLUTTER" --disable-analytics
  "$FLUTTER" config --enable-web
fi
"$FLUTTER" pub get
"$FLUTTER" build web --release ${API_URL:+--dart-define=API_URL=$API_URL}
