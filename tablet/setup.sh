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
echo
echo "2/5 Kamera"
read -r -p "IP-Adresse der Kamera (Tapo-App > Kamera > Einstellungen > Geräteinfo): " IP
read -r -p "Kamerakonto Benutzername: " CU
read -r -s -p "Kamerakonto Passwort (unsichtbar): " CP; echo
ENC_U=$(jq -rn --arg v "$CU" '$v|@uri'); ENC_P=$(jq -rn --arg v "$CP" '$v|@uri')
RTSP="rtsp://$ENC_U:$ENC_P@$IP:554/stream1"
echo
echo "3/5 Mit deiner Grow-App verbinden"
echo "Am Handy die Verbinden-Seite öffnen und auf 'Tablet-Code anzeigen' tippen."
read -r -p "Tablet-Code (6 Ziffern): " CODE
KEY=$(curl -sL -H 'Content-Type: text/plain;charset=utf-8' --data "{\"fn\":\"code\",\"code\":\"$CODE\"}" "$API" | jq -r 'if .ok then .r else empty end' 2>/dev/null)
if [ -z "$KEY" ]; then echo "Code ungültig oder abgelaufen. Bitte neu starten."; exit 1; fi
umask 077
cat > "$HOME/grow/.env" <<EOT
API='$API'
KEY='$KEY'
RTSP='$RTSP'
EOT
echo
echo "4/5 Programm laden und testen …"
curl -fsSL "$BASE/grow-cam.sh?v=$(date +%s)" -o "$HOME/grow/grow-cam.sh"
chmod 700 "$HOME/grow/grow-cam.sh"
if "$HOME/grow/grow-cam.sh" snap; then echo "Testbild ist in der App angekommen."; else echo "Testbild ging nicht. IP, Benutzer und Passwort prüfen, dann neu starten."; exit 1; fi
echo
echo "5/5 Automatik einschalten …"
( crontab -l 2>/dev/null | grep -v grow-cam.sh; echo "*/15 * * * * $HOME/grow/grow-cam.sh snap >> $HOME/grow/log.txt 2>&1"; echo "30 12 * * 0 $HOME/grow/grow-cam.sh vid >> $HOME/grow/log.txt 2>&1"; echo "5 4 * * * $HOME/grow/grow-cam.sh update >> $HOME/grow/log.txt 2>&1" ) | crontab -
cat > "$HOME/.termux/boot/grow.sh" <<'EOT'
#!/data/data/com.termux/files/usr/bin/bash
termux-wake-lock
crond
EOT
chmod 700 "$HOME/.termux/boot/grow.sh"
termux-wake-lock 2>/dev/null || true
pgrep crond >/dev/null || crond
echo
echo "Fertig. Alle 15 Minuten kommt ein Bild, sonntags um 12:30 ein Zeitraffer."
echo "Wichtig: Termux:Boot einmal öffnen, damit es nach einem Neustart wieder läuft."
