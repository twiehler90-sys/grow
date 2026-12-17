#!/data/data/com.termux/files/usr/bin/bash
# Grow-Tablet: Kamera-Station einrichten (Termux).
# Holt alle 15 Minuten ein Standbild der Tapo-Kamera und schickt es an deine Grow-App.
# Zugangsdaten bleiben nur auf diesem Tablet (~/grow/.env).
set -e
API='https://script.google.com/macros/s/AKfycbxx1A_g5JjywADHEOCETX3rGymjMt3mmDn6OgT6S2PB-KAfbJ52TxBz9tLgk3H-imsgaw/exec'
BASE='https://twiehler90-sys.github.io/grow/tablet'
echo
echo "=== Grow-Tablet einrichten ==="
echo "1/5 Programme installieren (dauert ein paar Minuten) …"
export DEBIAN_FRONTEND=noninteractive
O='-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold'
dpkg --configure -a >/dev/null 2>&1 || true
yes | pkg update >/dev/null 2>&1 || true
apt-get -y $O full-upgrade >"$HOME/grow-setup.log" 2>&1 || { echo "Update hat nicht geklappt. Bitte den Befehl noch einmal starten."; tail -5 "$HOME/grow-setup.log"; exit 1; }
apt-get -y $O install ffmpeg curl jq cronie termux-services >>"$HOME/grow-setup.log" 2>&1 || { echo "Installation hat nicht geklappt. Bitte den Befehl noch einmal starten."; tail -5 "$HOME/grow-setup.log"; exit 1; }
mkdir -p "$HOME/grow/img" "$HOME/.termux/boot"

# Beim zweiten Durchlauf nicht alles neu eintippen müssen
REUSE=
E="$HOME/grow/.env"
if [ -f "$E" ] && grep -q "^KEY='..*'" "$E" && grep -q "^RTSP='rtsp://" "$E"; then
  echo
  read -r -p "Kamera- und App-Daten von vorhin wiederverwenden? (Enter = ja, n = neu eingeben): " A
  case "$A" in n|N|nein|Nein) ;; *) REUSE=1 ;; esac
fi

if [ -n "$REUSE" ]; then
  KEY=$(. "$E"; printf '%s' "$KEY"); RTSP=$(. "$E"; printf '%s' "$RTSP")
  echo "2/5 + 3/5: gespeicherte Kamera- und App-Daten werden verwendet."
else
  echo
  echo "2/5 Kamera"
  read -r -p "IP-Adresse der Kamera (Tapo-App > Kamera > Einstellungen > Geräteinfo): " IP
  read -r -p "Kamerakonto Benutzername: " CU
  read -r -s -p "Kamerakonto Passwort (unsichtbar): " CP; echo
  IP=$(printf '%s' "$IP" | tr -d ' ')
  ENC_U=$(jq -rn --arg v "$CU" '$v|@uri'); ENC_P=$(jq -rn --arg v "$CP" '$v|@uri')
  RTSP="rtsp://$ENC_U:$ENC_P@$IP:554/stream1"
  echo
  echo "3/5 Mit deiner Grow-App verbinden"
  echo "Am Handy die Verbinden-Seite öffnen und auf 'Tablet-Code anzeigen' tippen."
  read -r -p "Tablet-Code (6 Ziffern): " CODE
  CODE=$(printf '%s' "$CODE" | tr -cd '0-9')
  KEY=$(curl -sL -H 'Content-Type: text/plain;charset=utf-8' --data "{\"fn\":\"code\",\"code\":\"$CODE\"}" "$API" | jq -r 'if .ok then .r else empty end' 2>/dev/null) || true
  if [ -z "$KEY" ]; then echo "Code ungültig oder abgelaufen. Bitte neu starten."; exit 1; fi
fi
umask 077
cat > "$E" <<EOT
API='$API'
KEY='$KEY'
RTSP='$RTSP'
EOT
echo
echo "4/5 Programm laden und testen (bis zu 2 Minuten) …"
curl -fsSL "$BASE/grow-cam.sh?v=$(date +%s)" -o "$HOME/grow/grow-cam.sh"
chmod 700 "$HOME/grow/grow-cam.sh"
if "$HOME/grow/grow-cam.sh" snap; then
  CAM=1; echo "Testbild ist in der App angekommen."
else
  CAM=
  echo "Das Testbild hat noch nicht geklappt. Der Grund steht eine Zeile darüber."
  echo "Steht dort 'Passwort falsch': Setup neu starten und bei der ersten Frage n tippen."
fi
echo
echo "5/5 Automatik einschalten …"
P=/data/data/com.termux/files/usr
# PATH fest eintragen: cron startet sonst mit einem Minimal-PATH und findet ffmpeg, curl und jq nicht
# "|| true": grep meldet bei leerer Liste einen Fehler, und set -e hätte den Zeitplan sonst leer gespeichert
( { crontab -l 2>/dev/null | grep -v 'grow-cam.sh' | grep -v '^PATH=' | grep -v '^SHELL='; } || true
  echo "SHELL=$P/bin/bash"
  echo "PATH=$P/bin"
  echo "*/15 * * * * $HOME/grow/grow-cam.sh snap >> $HOME/grow/log.txt 2>&1"
  echo "* * * * * $HOME/grow/grow-cam.sh poll >> $HOME/grow/log.txt 2>&1"
  echo "30 12 * * 0 $HOME/grow/grow-cam.sh vid >> $HOME/grow/log.txt 2>&1"
  echo "5 4 * * * $HOME/grow/grow-cam.sh update >> $HOME/grow/log.txt 2>&1" ) | crontab -
# Nach Neustart des Tablets: Wach-Sperre, Dienste und crond wieder starten (braucht die App Termux:Boot)
cat > "$HOME/.termux/boot/grow.sh" <<EOT
#!$P/bin/bash
termux-wake-lock
[ -f $P/etc/profile.d/start-services.sh ] && . $P/etc/profile.d/start-services.sh
sleep 5
pgrep -x crond >/dev/null || crond
EOT
chmod 700 "$HOME/.termux/boot/grow.sh"
termux-wake-lock 2>/dev/null || true
# crond als überwachten Dienst laufen lassen: stürzt er ab, startet termux-services ihn neu
if [ -f "$P/etc/profile.d/start-services.sh" ] && [ -d "$P/var/service/crond" ]; then
  . "$P/etc/profile.d/start-services.sh" >/dev/null 2>&1 || true
  sleep 2
  pkill -x crond 2>/dev/null || true
  sv-enable crond >/dev/null 2>&1 || true
  sleep 3
fi
pgrep -x crond >/dev/null || crond
if pgrep -x crond >/dev/null; then echo "Automatik läuft."; else echo "Automatik ließ sich nicht starten. Termux ganz schließen, neu öffnen und Setup noch einmal starten."; fi
echo
if [ -n "$CAM" ]; then
  echo "Fertig. Alle 15 Minuten kommt ein Bild, sonntags um 12:30 ein Zeitraffer."
  echo "„Neu laden“ in der App macht sofort ein neues Foto (nach etwa 1 Minute da)."
else
  echo "Eingerichtet. Die Automatik versucht es alle 15 Minuten von selbst:"
  echo "sobald die Kamera ein Bild liefert, kommen die Bilder in der App an – ohne neues Setup."
  echo "Was zuletzt passiert ist: tail -3 ~/grow/log.txt"
fi
echo
echo "WICHTIG, damit Android Termux nicht abschaltet:"
echo " 1. Android-Einstellungen > Apps > Termux > Akku: 'Nicht eingeschränkt' wählen."
echo " 2. Dasselbe für die App Termux:Boot. Termux:Boot einmal öffnen."
echo " 3. Termux nicht wegwischen. Die Termux-Mitteilung muss 'wake lock held' zeigen."
echo "Später prüfen, ob alles läuft: bash ~/grow/grow-cam.sh status"
