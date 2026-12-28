#!/usr/bin/env bash
# hermes-endpoint-fix — jalan termudah bila Hermes di Termux tidak bisa
# menjangkau endpoint publiknya sendiri ("Waiting for network",
# "No address associated with hostname").
#
# Yang dilakukan script ini, otomatis:
#   1. Membaca base_url dari ~/.hermes/config.yaml.
#   2. Menguji apakah host-nya bisa di-resolve DAN dihubungi dari Termux.
#      Kalau bisa, selesai — tidak ada yang diubah.
#   3. Kalau tidak bisa, mencari endpoint lokal yang hidup (server model
#      yang jalan di HP yang sama: 127.0.0.1, gateway, atau container),
#      membackup config, lalu mengganti base_url ke endpoint lokal itu.
#
# Pakai:
#   bash hermes-endpoint-fix.sh              # deteksi + perbaiki otomatis
#   bash hermes-endpoint-fix.sh --check      # hanya periksa, jangan ubah
#   bash hermes-endpoint-fix.sh http://172.28.12.30:3002/v1
#                                            # pakai endpoint lokal ini
#   HERMES_LOCAL_ENDPOINT=http://127.0.0.1:3001/v1 bash hermes-endpoint-fix.sh
set -u

CONFIG="${HERMES_HOME:-$HOME/.hermes}/config.yaml"
CHECK_ONLY=0
FORCED=""
for arg in "$@"; do
  case "$arg" in
    --check) CHECK_ONLY=1 ;;
    http://*|https://*) FORCED="$arg" ;;
    *) echo "Argumen tidak dikenal: $arg" >&2; exit 2 ;;
  esac
done

[ -f "$CONFIG" ] || { echo "Config tidak ditemukan: $CONFIG" >&2; exit 1; }

current="$(grep -E '^[[:space:]]*base_url:' "$CONFIG" | head -1 | sed -E 's/^[[:space:]]*base_url:[[:space:]]*//; s/^["'\'']//; s/["'\'']$//')"
[ -n "$current" ] || { echo "base_url tidak ada di $CONFIG" >&2; exit 1; }
echo "base_url sekarang: $current"

host_of() { echo "$1" | sed -E 's#^[a-z]+://([^/:]+).*#\1#'; }

# Endpoint dianggap hidup bila /models menjawab HTTP apa pun selain gagal
# koneksi (401 = hidup, hanya butuh API key).
alive() {
  local url="${1%/}" code
  code="$(curl -s -o /dev/null -w '%{http_code}' --connect-timeout 3 --max-time 6 "$url/models" 2>/dev/null)" || return 1
  [ -n "$code" ] && [ "$code" != "000" ]
}

resolves() {
  python3 -c 'import socket,sys; socket.getaddrinfo(sys.argv[1], None)' "$1" 2>/dev/null
}

host="$(host_of "$current")"
if [ -z "$FORCED" ] && resolves "$host" && alive "$current"; then
  echo "OK: $host bisa di-resolve dan endpoint menjawab. Tidak ada yang diubah."
  exit 0
fi
if [ -z "$FORCED" ]; then
  echo "Endpoint publik tidak terjangkau dari Termux ini (DNS/koneksi gagal)."
fi

# Kandidat endpoint lokal: yang dipaksakan, env, localhost, gateway default,
# dan alamat .1 dari subnet lokal (container di HP yang sama biasanya di sini).
candidates=""
[ -n "$FORCED" ] && candidates="$FORCED"
[ -n "${HERMES_LOCAL_ENDPOINT:-}" ] && candidates="$candidates $HERMES_LOCAL_ENDPOINT"
ports="3001 3002 8080 8000 11434 1234"
for p in $ports; do candidates="$candidates http://127.0.0.1:$p/v1"; done
gw="$(ip route 2>/dev/null | awk '/^default/ {print $3; exit}')"
[ -n "$gw" ] && for p in $ports; do candidates="$candidates http://$gw:$p/v1"; done
for ip in $(ip -4 addr 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1); do
  case "$ip" in 127.*) continue ;; esac
  base="$(echo "$ip" | sed -E 's/\.[0-9]+$/.1/')"
  for p in $ports; do candidates="$candidates http://$base:$p/v1"; done
done

found=""
for c in $candidates; do
  [ "$c" = "$current" ] && continue
  if alive "$c"; then found="$c"; break; fi
done

if [ -z "$found" ]; then
  echo "Tidak ada endpoint lokal yang hidup ketemu otomatis." >&2
  echo "Jalankan server modelmu di HP ini, lalu ulangi dengan alamatnya:" >&2
  echo "  bash hermes-endpoint-fix.sh http://<ip-lokal>:<port>/v1" >&2
  exit 1
fi
echo "Endpoint lokal hidup: $found"

if [ "$CHECK_ONLY" = 1 ]; then
  echo "--check: config tidak diubah. Jalankan tanpa --check untuk menerapkan."
  exit 0
fi

backup="$CONFIG.bak-endpoint-$(date +%Y%m%d%H%M%S)"
cp "$CONFIG" "$backup"
# Ganti hanya baris base_url pertama; baris lain tidak disentuh.
python3 - "$CONFIG" "$found" <<'PY'
import re, sys
path, new = sys.argv[1], sys.argv[2]
text = open(path).read()
text, n = re.subn(r'(?m)^(\s*base_url:\s*).*$', r'\g<1>' + new, text, count=1)
assert n == 1, "base_url tidak ditemukan"
open(path, 'w').write(text)
PY
echo "base_url diganti: $current -> $found"
echo "Backup config: $backup"
if command -v hermes >/dev/null 2>&1; then
  echo "Restart gateway supaya config baru dipakai..."
  hermes gateway restart 2>/dev/null || echo "Restart manual: hermes gateway"
fi
echo "Selesai. Tes: kirim pesan ke bot / jalankan hermes chat."
