# SörchleRace-Rennserver für Render.com (Gratis-Webservice, Docker)
FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates wget unzip python3 libfontconfig1 \
 && rm -rf /var/lib/apt/lists/*

# Godot in der gleichen Version wie das Spiel (ohne Bildschirm)
ARG GODOT_VERSION=4.7.2
RUN wget -q "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" -O /tmp/godot.zip \
 && unzip -q /tmp/godot.zip -d /tmp/godot \
 && mv "/tmp/godot/Godot_v${GODOT_VERSION}-stable_linux.x86_64" /usr/local/bin/godot \
 && chmod +x /usr/local/bin/godot \
 && rm -rf /tmp/godot /tmp/godot.zip

WORKDIR /app
COPY server.gd proxy.py start.sh ./
RUN chmod +x start.sh

# Render setzt PORT selbst (meist 10000); der Godot-Server läuft intern auf GAME_PORT
ENV GAME_PORT=8911
CMD ["./start.sh"]
