# SörchleRace-Rennserver auf Render.com

Dieser Ordner enthält alles, damit der Rennserver gratis im Internet läuft.
Dann kannst du auch unterwegs über mobile Daten spielen, auf iPhone, iPad und Android.

| Datei | Wozu |
|---|---|
| `server.gd` | der Rennserver (Räume, Raumcode, automatisches Füllen), gleich wie zu Hause |
| `proxy.py` | kleiner Vermittler: hört auf Renders Port, beantwortet `/` mit «OK» und reicht die Spiel-Verbindungen an den Rennserver weiter |
| `start.sh` | startet beides im Container |
| `Dockerfile` | Bauplan für Render: lädt Godot 4.7.2 und Python |
| `render.yaml` | Einstellungen für Render: Gratis-Plan, Healthcheck auf `/` |

## Schritt für Schritt

1. **GitHub:** Erstelle ein neues Repository, z. B. `soerchle-race-server`. Lade die
   Dateien aus diesem Ordner hoch, und zwar direkt ins Hauptverzeichnis, nicht in einen
   Unterordner. So geht es: «Add file» → «Upload files» → alle 6 Dateien hineinziehen → «Commit changes».
2. **Render:** Melde dich auf render.com an und wähle «New» → «Blueprint».
   Wähle dein GitHub-Repository. Render findet `render.yaml` von selbst.
   Klicke auf «Apply». Der erste Aufbau dauert etwa 5 Minuten.
3. **Testen:** Öffne die Adresse, die Render anzeigt (z. B. `https://soerchle-race-server.onrender.com`),
   im Browser. Dort muss «SörchleRace-Server läuft» stehen.
4. **Spiel:** Trage in `main.gd` bei `SERVER_URL` dieselbe Adresse ein, aber mit `wss://`
   statt `https://`:
   `const SERVER_URL := "wss://soerchle-race-server.onrender.com"`
   Danach das Spiel neu für iOS und Android exportieren.

## Gut zu wissen

- Der Gratis-Server **schläft nach 15 Minuten ohne Spieler**. Die erste Verbindung danach
  dauert etwa eine Minute. Am einfachsten öffnest du vor dem Spielen kurz die Adresse im Browser.
- Wenn du `server.gd` änderst, musst du die neue Datei wieder auf GitHub hochladen.
  Render baut dann automatisch neu.
- Zu Hause im WLAN funktioniert weiterhin der alte Weg (`start_server.command`).
