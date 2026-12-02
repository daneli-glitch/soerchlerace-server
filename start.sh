#!/bin/bash
# Startet im Render-Container den Godot-Rennserver (intern) und davor den Vermittler.
# Stürzt einer der beiden ab, beendet sich der Container und Render startet ihn neu.
cd "$(dirname "$0")"
export GAME_PORT="${GAME_PORT:-8911}"
godot --headless --script server.gd &
sleep 1
python3 proxy.py &
wait -n
exit 1
