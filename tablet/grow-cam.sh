#!/data/data/com.termux/files/usr/bin/bash
# Grow-Tablet: Standbild (snap), Wochen-Zeitraffer (vid), Selbst-Update (update)
. "$HOME/grow/.env"
D="$HOME/grow/img"; T="$HOME/grow/tmp"; mkdir -p "$D" "$T"
post() { curl -sSL --max-time 120 -H 'Content-Type: text/plain;charset=utf-8' --data-binary @"$1" "$API"; }

snap() {
  f="$D/$(date +%Y%m%d-%H%M).jpg"
  h=${RTSP#*@}; h=${h%%:*}; ok=
  for v in "stream1 tcp" "stream2 tcp" "stream1 udp" "stream2 udp"; do
    set -- $v
    timeout 30 ffmpeg -loglevel error -rtsp_transport "$2" -i "${RTSP%/*}/$1" -frames:v 1 -vf scale=1280:-2 -q:v 5 -y "$f" 2>"$T/err" && [ -s "$f" ] && { ok=1; break; }
  done
  if [ -z "$ok" ]; then
    if grep -qi '401\|unauthor' "$T/err"; then why="Benutzer oder Passwort vom Kamerakonto falsch"
    elif ! timeout 6 bash -c "exec 3<>/dev/tcp/$h/554" 2>/dev/null; then why="Kamera-Port 554 zu: in der Tapo-App 'Kompatibilität mit Drittanbietern' einschalten bzw. IP $h prüfen"
    else why="Kamera antwortet, schickt aber kein Bild. Bitte: bash ~/grow/grow-cam.sh test"; fi
    rm -f "$T/err" "$f"; echo "$(date) Kamera nicht erreichbar: $why"; return 1
  fi
  rm -f "$T/err"
  st=$(ffmpeg -loglevel error -i "$f" -vf signalstats,metadata=print:file=- -f null - 2>/dev/null)
  y=$(printf '%s\n' "$st" | sed -n 's/.*signalstats.YAVG=\([0-9.]*\).*/\1/p' | head -1); y=${y:-null}
  s=$(printf '%s\n' "$st" | sed -n 's/.*signalstats.SATAVG=\([0-9.]*\).*/\1/p' | head -1); s=${s:-null}
  echo "$y $s" > "$f.txt"
  base64 -w0 "$f" > "$T/b64"
  jq -n --arg k "$KEY" --rawfile b "$T/b64" --argjson y "$y" --argjson s "$s" '{k:$k,fn:"camUp",a:[({b64:$b,y:$y,s:$s}|tojson)]}' > "$T/body"
  r=$(post "$T/body"); rm -f "$T/body" "$T/b64"
  if printf '%s' "$r" | jq -e '.ok' >/dev/null 2>&1; then echo "$(date) ok y=$y s=$s"; else echo "$(date) Upload-Fehler: $(printf '%s' "$r" | head -c 200)"; return 1; fi
  find "$D" -type f -mtime +8 -delete 2>/dev/null
}

vid() {
  # ein Bild pro Stunde der letzten 7 Tage, nur Bilder mit Licht an
  ls "$D"/*.jpg 2>/dev/null | sort | while read -r f; do
    b=$(basename "$f" .jpg); m=${b#*-}; m=${m:2:2}
    [ "$m" -lt 15 ] || continue
    [ -n "$(find "$f" -mtime -7)" ] || continue
    read -r y s < "$f.txt" 2>/dev/null || continue
    awk -v y="$y" -v s="$s" 'BEGIN{exit !(y>=40 && s>=8)}' || continue
    echo "file '$f'"; echo "duration 0.1"
  done > "$T/list"
  n=$(grep -c '^file' "$T/list" || true)
  [ "${n:-0}" -ge 10 ] || { echo "$(date) Zu wenig Bilder für Zeitraffer ($n)"; return 0; }
  out="$T/zeitraffer.mp4"
  ffmpeg -loglevel error -f concat -safe 0 -i "$T/list" -vf "scale=1280:-2,format=yuv420p" -r 25 -c:v libx264 -preset veryfast -crf 28 -y "$out" || return 1
  base64 -w0 "$out" > "$T/b64"
  name="Zeitraffer bis $(date +%Y-%m-%d)"
  jq -n --arg k "$KEY" --rawfile b "$T/b64" --arg n "$name" '{k:$k,fn:"camVid",a:[({b64:$b,name:$n}|tojson)]}' > "$T/body"
  r=$(post "$T/body"); rm -f "$T/body" "$T/b64" "$out"
  printf '%s' "$r" | jq -e '.ok' >/dev/null 2>&1 && echo "$(date) Zeitraffer hochgeladen ($n Bilder)" || echo "$(date) Zeitraffer-Fehler: $(printf '%s' "$r" | head -c 200)"
}

test() {
  h=${RTSP#*@}; h=${h%%:*}
  echo "Kamera $h"
  timeout 6 bash -c "exec 3<>/dev/tcp/$h/554" 2>/dev/null && echo "Port 554: offen" || echo "Port 554: ZU"
  for v in "stream1 tcp" "stream2 tcp" "stream1 udp"; do
    set -- $v; rm -f "$T/t.jpg"
    echo "--- $1 $2"
    timeout 25 ffmpeg -hide_banner -loglevel verbose -rtsp_transport "$2" -i "${RTSP%/*}/$1" -frames:v 1 -y "$T/t.jpg" 2>&1 | sed 's#rtsp://[^ ]*#rtsp://...#g' | grep -v '^ *$' | tail -3
    [ "${PIPESTATUS[0]}" = 124 ] && echo "(nach 25 s abgebrochen)"
    [ -s "$T/t.jpg" ] && echo "BILD OK"
  done
  rm -f "$T/t.jpg"
}

update() {
  curl -fsSL "https://twiehler90-sys.github.io/grow/tablet/grow-cam.sh?v=$(date +%s)" -o "$T/new.sh" && bash -n "$T/new.sh" && mv "$T/new.sh" "$HOME/grow/grow-cam.sh" && chmod 700 "$HOME/grow/grow-cam.sh"
  [ "$(wc -l < "$HOME/grow/log.txt" 2>/dev/null || echo 0)" -gt 3000 ] && tail -n 1000 "$HOME/grow/log.txt" > "$T/l" && mv "$T/l" "$HOME/grow/log.txt"
  return 0
}

case "$1" in snap) snap ;; vid) vid ;; update) update ;; test) test ;; *) echo "Aufruf: grow-cam.sh snap|vid|update|test" ;; esac
