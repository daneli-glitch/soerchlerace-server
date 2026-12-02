#!/usr/bin/env python3
# SörchleRace auf Render.com: kleiner Vermittler vor dem Godot-Rennserver.
#
# - hört auf dem Port, den Render vorgibt (Umgebungsvariable PORT)
# - normale Webanfragen (z. B. Render-Healthcheck auf "/") bekommen "200 OK"
# - WebSocket-Verbindungen vom Spiel werden unverändert an den Godot-Server
#   weitergereicht (interner Port GAME_PORT, Standard 8911)
#
# Render übernimmt die Verschlüsselung: das Spiel verbindet sich mit wss://...onrender.com,
# hier kommt die Verbindung bereits entschlüsselt an. Nur Python-Bordmittel, nichts zu installieren.

import asyncio
import os

PORT = int(os.environ.get("PORT", "10000"))
GAME_PORT = int(os.environ.get("GAME_PORT", "8911"))
OK_BODY = "SörchleRace-Server läuft\n".encode("utf-8")


async def pipe(reader, writer):
    # Daten in eine Richtung durchreichen, bis eine Seite die Verbindung schliesst
    try:
        while True:
            data = await reader.read(65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except Exception:
        pass
    finally:
        try:
            writer.close()
        except Exception:
            pass


async def handle(reader, writer):
    try:
        head = b""
        while b"\r\n\r\n" not in head and len(head) < 16384:
            chunk = await asyncio.wait_for(reader.read(4096), timeout=15)
            if not chunk:
                break
            head += chunk
        if b"upgrade: websocket" in head.lower():
            game_reader, game_writer = await asyncio.open_connection("127.0.0.1", GAME_PORT)
            game_writer.write(head)          # Handschlag unverändert an Godot weitergeben
            await game_writer.drain()
            await asyncio.gather(pipe(reader, game_writer), pipe(game_reader, writer))
        else:
            # Healthcheck / Aufwecken / Test im Browser
            writer.write(
                b"HTTP/1.1 200 OK\r\n"
                b"Content-Type: text/plain; charset=utf-8\r\n"
                + b"Content-Length: " + str(len(OK_BODY)).encode() + b"\r\n"
                b"Connection: close\r\n\r\n" + OK_BODY
            )
            await writer.drain()
            writer.close()
    except Exception:
        try:
            writer.close()
        except Exception:
            pass


async def main():
    server = await asyncio.start_server(handle, "0.0.0.0", PORT)
    print(f"Vermittler hört auf Port {PORT}, Rennserver intern auf Port {GAME_PORT}", flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
