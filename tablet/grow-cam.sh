#!/data/data/com.termux/files/usr/bin/bash
# Grow-Tablet: Standbild (snap), Foto auf Knopfdruck (poll), Wochen-Zeitraffer (vid), Selbst-Update (update), Diagnose (test)
. "$HOME/grow/.env"
D="$HOME/grow/img"; T="$HOME/grow/tmp"; mkdir -p "$D" "$T"
post() { curl -sSL --max-time 120 -H 'Content-Type: text/plain;charset=utf-8' --data-binary @"$1" "$API"; }

# Ein Bild holen: grab <stream1|stream2> <tcp|udp> <datei> [loglevel]
# -timeout: ffmpeg gibt nach 10 s Stille selbst auf, statt endlos zu warten.
# timeout -s INT: ffmpeg wird sanft beendet und meldet sich bei der Kamera ab,
# damit keine halb offenen Verbindungen die wenigen Stream-Plätze der Kamera belegen.
grab() {
  timeout -s INT -k 5 30 ffmpeg -hide_banner -nostdin -loglevel "${4:-warning}" \
    -rtsp_transport "$2" -timeout 10000000 -allowed_media_types video \
    -i "${RTSP%/*}/$1" -frames:v 1 -vf scale=1280:-2 -q:v 5 -y "$3"
}
host() { h=${RTSP#*@}; h=${h%%:*}; }
port_open() { timeout 6 bash -c "exec 3<>/dev/tcp/$h/554" 2>/dev/null; }
hide() { sed 's#rtsp://[^ ]*#rtsp://...#g' | grep -v '^ *$'; }
# Nur ein Foto gleichzeitig (Zeitplan und Knopfdruck). Sperre älter als 4 Min = hängengeblieben.
lock() {
  if ! mkdir "$T/lock" 2>/dev/null; then
    [ -n "$(find "$T/lock" -maxdepth 0 -mmin +4 2>/dev/null)" ] && rmdir "$T/lock" 2>/dev/null && mkdir "$T/lock" 2>/dev/null || return 1
  fi
  trap 'rmdir "$T/lock" 2>/dev/null' EXIT
}
# Zeitplan um die minütliche Nachfrage (Foto auf Knopfdruck) ergänzen, falls sie noch fehlt
cronfix() {
  crontab -l 2>/dev/null | grep -q 'grow-cam.sh poll' && return 0
  { crontab -l 2>/dev/null; echo "* * * * * $HOME/grow/grow-cam.sh poll >> $HOME/grow/log.txt 2>&1"; } | crontab - && echo "$(date) Foto auf Knopfdruck eingeschaltet"
}

snap() {
  cronfix
  lock || { echo "$(date) Foto läuft schon"; return 0; }
  f="$D/$(date +%Y%m%d-%H%M).jpg"
  host; ok=; : > "$T/err"
  for v in "stream1 tcp" "stream2 tcp" "stream1 udp" "stream2 udp"; do
    set -- $v
    grab "$1" "$2" "$f" 2>>"$T/err" && [ -s "$f" ] && { ok=1; break; }
    sleep 3
  done
  if [ -z "$ok" ]; then
    e=$(hide < "$T/err" | tail -1)
    if grep -qi '401\|unauthor' "$T/err"; then why="Benutzer oder Passwort vom Kamerakonto falsch (Tapo-App > Kamera > Einstellungen > Erweiterte Einstellungen > Kamerakonto)"
    elif grep -qi '453\|bandwidth\|503' "$T/err"; then why="Kamera ist besetzt: Live-Ansicht in der Tapo-App schließen"
    elif ! port_open; then why="Kamera-Port 554 zu: IP $h prüfen bzw. in der Tapo-App 'Kompatibilität mit Drittanbietern' einschalten"
    else why="Kamera antwortet, schickt aber kein Bild. Tapo-App ganz schließen, 'Kompatibilität mit Drittanbietern' einschalten (Tapo-App > Ich > Tapo Lab), Kamera einmal neu starten. (${e:-keine Meldung})"; fi
    rm -f "$T/err" "$f"; echo "$(date) Kamera nicht erreichbar: $why"; return 1
  fi
  rm -f "$T/err"
  st=$(ffmpeg -nostdin -loglevel error -i "$f" -vf signalstats,metadata=print:file=- -f null - 2>/dev/null)
  y=$(printf '%s\n' "$st" | sed -n 's/.*signalstats.YAVG=\([0-9.]*\).*/\1/p' | head -1); y=${y:-null}
  s=$(printf '%s\n' "$st" | sed -n 's/.*signalstats.SATAVG=\([0-9.]*\).*/\1/p' | head -1); s=${s:-null}
  echo "$y $s" > "$f.txt"
  base64 -w0 "$f" > "$T/b64"
  jq -n --arg k "$KEY" --rawfile b "$T/b64" --argjson y "$y" --argjson s "$s" '{k:$k,fn:"camUp",a:[({b64:$b,y:$y,s:$s}|tojson)]}' > "$T/body"
  r=$(post "$T/body"); rm -f "$T/body" "$T/b64"
  if printf '%s' "$r" | jq -e '.ok' >/dev/null 2>&1; then echo "$(date) ok y=$y s=$s"; else echo "$(date) Upload-Fehler: $(printf '%s' "$r" | head -c 200)"; return 1; fi
  find "$D" -type f -mtime +8 -delete 2>/dev/null
}

# Jede Minute: Hat jemand in der App auf „Neu laden“ getippt? Dann sofort ein Foto.
poll() {
  jq -n --arg k "$KEY" '{k:$k,fn:"camPoll",a:[]}' > "$T/pbody"
  r=$(post "$T/pbody" 2>/dev/null); rm -f "$T/pbody"
  [ "$(printf '%s' "$r" | jq -r '.r // empty' 2>/dev/null)" = 1 ] || return 0
  echo "$(date) Foto angefordert"; snap
}

vid() {
  # ein Bild pro Stunde der letzten 7 Tage, nur Bilder mit Licht an
  ls "$D"/*.jpg 2>/dev/null | sort | while read -r f; do
    b=$(basename "$f" .jpg); m=${b#*-}; m=${m:2:2}
    [ "$m" -lt 15 ] || continue
    [ -n "$(find "$f" -mtime -7)" ] || continue
    read -r y s < "$f.txt" 2>/dev/null || continue
    awk -v y="$y" -v s="$s" 'BEGIN{exit !(y>=40 && s>=3)}' || continue
    echo "file '$f'"; echo "duration 0.1"
  done > "$T/list"
  n=$(grep -c '^file' "$T/list" || true)
  [ "${n:-0}" -ge 10 ] || { echo "$(date) Zu wenig Bilder für Zeitraffer ($n)"; return 0; }
  out="$T/zeitraffer.mp4"
  ffmpeg -nostdin -loglevel error -f concat -safe 0 -i "$T/list" -vf "scale=1280:-2,format=yuv420p" -r 25 -c:v libx264 -preset veryfast -crf 28 -y "$out" || return 1
  base64 -w0 "$out" > "$T/b64"
  name="Zeitraffer bis $(date +%Y-%m-%d)"
  jq -n --arg k "$KEY" --rawfile b "$T/b64" --arg n "$name" '{k:$k,fn:"camVid",a:[({b64:$b,name:$n}|tojson)]}' > "$T/body"
  r=$(post "$T/body"); rm -f "$T/body" "$T/b64" "$out"
  printf '%s' "$r" | jq -e '.ok' >/dev/null 2>&1 && echo "$(date) Zeitraffer hochgeladen ($n Bilder)" || echo "$(date) Zeitraffer-Fehler: $(printf '%s' "$r" | head -c 200)"
}

test() {
  host
  echo "Kamera $h"
  port_open && echo "Port 554: offen" || echo "Port 554: ZU"
  for v in "stream1 tcp" "stream2 tcp" "stream1 udp" "stream2 udp"; do
    set -- $v; rm -f "$T/t.jpg"
    echo "--- $1 $2"
    grab "$1" "$2" "$T/t.jpg" verbose 2>&1 | hide | tail -4
    [ "${PIPESTATUS[0]}" = 124 ] && echo "(nach 30 s abgebrochen)"
    [ -s "$T/t.jpg" ] && echo "BILD OK"
  done
  rm -f "$T/t.jpg"
}

update() {
  curl -fsSL "https://twiehler90-sys.github.io/grow/tablet/grow-cam.sh?v=$(date +%s)" -o "$T/new.sh" && bash -n "$T/new.sh" && mv "$T/new.sh" "$HOME/grow/grow-cam.sh" && chmod 700 "$HOME/grow/grow-cam.sh" && "$HOME/grow/grow-cam.sh" cronfix
  [ "$(wc -l < "$HOME/grow/log.txt" 2>/dev/null || echo 0)" -gt 3000 ] && tail -n 1000 "$HOME/grow/log.txt" > "$T/l" && mv "$T/l" "$HOME/grow/log.txt"
  return 0
}

status() {
  if pgrep -x crond >/dev/null; then echo "Automatik: läuft"; else echo "Automatik: AUS. Setup neu starten (Enter drücken, um die alten Daten zu nehmen)."; fi
  if crontab -l 2>/dev/null | grep -q 'grow-cam.sh snap'; then echo "Zeitplan: alle 15 Minuten"; else echo "Zeitplan: FEHLT. Setup neu starten."; fi
  if crontab -l 2>/dev/null | grep -q 'grow-cam.sh poll'; then echo "Foto auf Knopfdruck: an"; else echo "Foto auf Knopfdruck: aus (kommt mit dem nächsten Bild von selbst)"; fi
  echo "Letzte Einträge:"
  tail -5 "$HOME/grow/log.txt" 2>/dev/null || echo "(noch keine)"
}

case "$1" in snap) snap ;; poll) poll ;; vid) vid ;; update) update ;; test) test ;; status) status ;; cronfix) cronfix ;; *) echo "Aufruf: grow-cam.sh snap|poll|vid|update|test|status" ;; esac
