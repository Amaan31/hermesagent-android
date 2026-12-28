#!/data/data/com.termux/files/usr/bin/bash
set -Eeuo pipefail

INSTALL_URL="${HERMES_RECOVERY_INSTALL_URL:-https://raw.githubusercontent.com/Amaan31/hermesagent-android/main/install.sh}"

# Jalur root/su bisa gagal DNS sejak unduhan bootstrap, jadi resolver
# diperbaiki paling awal, sebelum curl pertama. Lihat ensure_dns di bawah.
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
export PREFIX
if ! curl -s -o /dev/null --connect-timeout 4 --max-time 8 \
    https://packages.termux.dev/ 2>/dev/null; then
  if [ -f "$PREFIX/etc/resolv.conf" ] && [ ! -f "$PREFIX/etc/resolv.conf.hermes-backup" ]; then
    cp -p "$PREFIX/etc/resolv.conf" "$PREFIX/etc/resolv.conf.hermes-backup" 2>/dev/null || true
  fi
  mkdir -p "$PREFIX/etc" 2>/dev/null || true
  printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$PREFIX/etc/resolv.conf" 2>/dev/null || true
fi

# A program launched by a streamed `curl | bash` installer shares the script's
# input pipe and can accidentally consume commands that Bash has not read yet.
# Materialize the installer first; pkg/apt get /dev/null, setup awal membaca
# jawaban dari terminal (/dev/tty) supaya curl | bash tetap bisa tanya-jawab.
if [ "${HERMES_RECOVERY_FILE_RUN:-0}" != 1 ] && [ -z "${BASH_SOURCE[0]:-}" ]; then
  bootstrap_dir="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
  mkdir -p "$bootstrap_dir"
  bootstrap="$(mktemp "$bootstrap_dir/hermes-recovery.XXXXXX")"
  trap 'rm -f "$bootstrap"' EXIT
  curl -fsSL --retry 6 --retry-all-errors "$INSTALL_URL" -o "$bootstrap"
  if (exec 3</dev/tty) 2>/dev/null; then bootstrap_input=/dev/tty; else bootstrap_input=/dev/null; fi
  if HERMES_RECOVERY_FILE_RUN=1 bash "$bootstrap" <"$bootstrap_input"; then
    bootstrap_status=0
  else
    bootstrap_status=$?
  fi
  rm -f "$bootstrap"
  trap - EXIT
  exit "$bootstrap_status"
fi


# apt Termux menolak jalan sebagai root, jadi installer yang dimulai lewat
# su/root turun sendiri ke user aplikasi Termux sebelum menyentuh apt.
if [ "$(id -u 2>/dev/null || printf 1)" = 0 ] && [ "${HERMES_ROOT_REEXEC:-0}" != 1 ]; then
  termux_uid="$(stat -c %u "$PREFIX" 2>/dev/null || true)"
  if [ -n "$termux_uid" ] && [ "$termux_uid" != 0 ] && [ -n "${BASH_SOURCE[0]:-}" ]; then
    printf 'Installer jalan sebagai root; turun ke user Termux (uid %s)...\n' "$termux_uid"
    if (exec 3</dev/tty) 2>/dev/null; then root_input=/dev/tty; else root_input=/dev/null; fi
    exec su -G 3003 -G 3004 "$termux_uid" -c "env HOME=/data/data/com.termux/files/home PREFIX=$PREFIX PATH=$PREFIX/bin:/system/bin TMPDIR=$PREFIX/tmp HERMES_RECOVERY_FILE_RUN=1 HERMES_ROOT_REEXEC=1 bash '${BASH_SOURCE[0]}' <$root_input"
  fi
fi

EXPECTED_PREFIX=/data/data/com.termux/files/usr
PRIMARY_SOURCE='deb https://packages.termux.dev/apt/termux-main stable main'
PACKAGE_VERSION='1.1.1-1'
PACKAGE_FILENAME="hermes-agent_${PACKAGE_VERSION}_aarch64.deb"
PACKAGE_SHA256='3a60df7d6f279f45dac90f5b3522ee3c7e28e2738d18f69de17977218845709d'
PACKAGE_RELEASE_URL='https://github.com/Amaan31/hermesagent-android/releases/download/hermes-agent-termux-1.1.1-1/hermes-agent_1.1.1-1_aarch64.deb'
PACKAGE_ORACLE_URL="http://144.21.61.111/termux/pool/main/$PACKAGE_FILENAME"
MIN_PACKAGE_VERSION="$PACKAGE_VERSION"
RECOVERY_MAX_TOKENS="${HERMES_RECOVERY_MAX_TOKENS:-8192}"

fail() { printf 'Hermes recovery failed: %s\n' "$*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

verify_package() {
  [ -f "$1" ] &&
    printf '%s  %s\n' "$PACKAGE_SHA256" "$1" | sha256sum -c - >/dev/null 2>&1
}

file_size() {
  if [ -f "$1" ]; then
    wc -c < "$1"
  else
    printf 0
  fi
}

package_status() {
  dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true
}

remove_incomplete_package() {
  incomplete_package="$1"
  incomplete_label="$2"
  incomplete_status="$(package_status "$incomplete_package")"
  case "$incomplete_status" in
    ''|not-installed|config-files|installed) return 0 ;;
  esac
  printf 'Removing incomplete %s package state (%s).\n' \
    "$incomplete_label" "$incomplete_status"
  dpkg --force-not-root --force-script-chrootless --remove --force-depends "$incomplete_package" </dev/null
}

download_verified_package() {
  cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/hermes-recovery"
  complete="$cache_dir/$PACKAGE_FILENAME"
  partial="$complete.part"
  apt_partial="$PREFIX/var/cache/apt/archives/partial/$PACKAGE_FILENAME"
  mkdir -p "$cache_dir"

  if verify_package "$complete"; then
    printf '%s\n' "$complete"
    return 0
  fi
  rm -f "$complete"

  if [ ! -e "$partial" ] && [ -s "$apt_partial" ]; then
    cp "$apt_partial" "$partial"
    printf "Recovered %s bytes from APT's interrupted package download.\n" \
      "$(file_size "$partial")" >&2
  fi

  if verify_package "$partial"; then
    mv -f "$partial" "$complete"
    printf '%s\n' "$complete"
    return 0
  fi

  for package_url in "$PACKAGE_RELEASE_URL" "$PACKAGE_ORACLE_URL"; do
    partial_bytes="$(file_size "$partial")"
    printf 'Downloading %s (resuming from %s bytes)...\n' \
      "$PACKAGE_FILENAME" "$partial_bytes" >&2
    if curl -fL --http1.1 --continue-at - \
      --connect-timeout 20 \
      --retry 20 --retry-delay 3 --retry-max-time 1800 \
      --retry-all-errors --retry-connrefused \
      --output "$partial" "$package_url"; then
      if verify_package "$partial"; then
        mv -f "$partial" "$complete"
        printf '%s\n' "$complete"
        return 0
      fi
      printf 'Downloaded bytes failed the pinned SHA-256 check; trying the alternate source.\n' >&2
      rm -f "$partial"
    else
      partial_bytes="$(file_size "$partial")"
      printf 'Transfer stopped at %s bytes; trying the alternate source with the same partial file.\n' \
        "$partial_bytes" >&2
    fi
  done

  if verify_package "$partial"; then
    mv -f "$partial" "$complete"
    printf '%s\n' "$complete"
    return 0
  fi
  partial_bytes="$(file_size "$partial")"
  fail "package transfer is still incomplete at $partial_bytes bytes; rerun the same curl command to resume it"
}


# Bug jaringan 28 Des 2026: Hermes di Termux bisa gagal me-resolve alamat
# publik endpoint-nya sendiri ("Waiting for network", "No address associated
# with hostname") padahal server modelnya jalan di HP yang sama. Jalan
# termudahnya dikonfigurasi sekalian di awal install: uji base_url yang ada,
# dan bila tidak terjangkau dari Termux, arahkan otomatis ke endpoint lokal
# yang hidup. Idempoten: endpoint yang sudah terjangkau tidak diubah.
endpoint_alive() {
  endpoint_code="$(curl -s -o /dev/null -w '%{http_code}' \
    --connect-timeout 3 --max-time 6 "${1%/}/models" 2>/dev/null)" || return 1
  [ -n "$endpoint_code" ] && [ "$endpoint_code" != 000 ]
}

configure_reachable_endpoint() {
  endpoint_config="${HERMES_HOME:-$HOME/.hermes}/config.yaml"
  [ -f "$endpoint_config" ] || return 0
  endpoint_current="$(grep -E '^[[:space:]]*base_url:' "$endpoint_config" | head -1 | \
    sed -E 's/^[[:space:]]*base_url:[[:space:]]*//; s/^["'\'']//; s/["'\'']$//' || true)"
  [ -n "$endpoint_current" ] || return 0
  if endpoint_alive "$endpoint_current"; then
    printf 'Endpoint Hermes terjangkau dari Termux: %s\n' "$endpoint_current"
    return 0
  fi
  printf 'Endpoint %s tidak terjangkau dari Termux; mencari endpoint lokal...\n' \
    "$endpoint_current"
  endpoint_candidates=""
  [ -n "${HERMES_LOCAL_ENDPOINT:-}" ] && \
    endpoint_candidates="$endpoint_candidates $HERMES_LOCAL_ENDPOINT"
  for endpoint_port in 3001 3002 8080 8000 11434 1234; do
    endpoint_candidates="$endpoint_candidates http://127.0.0.1:$endpoint_port/v1"
  done
  if command -v ip >/dev/null 2>&1; then
    endpoint_gateway="$(ip route 2>/dev/null | awk '/^default/ {print $3; exit}')"
    if [ -n "$endpoint_gateway" ]; then
      for endpoint_port in 3001 3002 8080 8000 11434 1234; do
        endpoint_candidates="$endpoint_candidates http://$endpoint_gateway:$endpoint_port/v1"
      done
    fi
    for endpoint_ip in $(ip -4 addr 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1); do
      case "$endpoint_ip" in 127.*) continue ;; esac
      endpoint_base="$(printf '%s' "$endpoint_ip" | sed -E 's/\.[0-9]+$/.1/')"
      for endpoint_port in 3001 3002 8080 8000 11434 1234; do
        endpoint_candidates="$endpoint_candidates http://$endpoint_base:$endpoint_port/v1"
      done
    done
  fi
  endpoint_found=""
  for endpoint_candidate in $endpoint_candidates; do
    [ "$endpoint_candidate" = "$endpoint_current" ] && continue
    if endpoint_alive "$endpoint_candidate"; then
      endpoint_found="$endpoint_candidate"
      break
    fi
  done
  if [ -z "$endpoint_found" ]; then
    printf 'Tidak ada endpoint lokal yang hidup; base_url tidak diubah.\n' >&2
    printf 'Jalankan server model di HP ini lalu ulangi installer, atau set HERMES_LOCAL_ENDPOINT.\n' >&2
    return 0
  fi
  endpoint_backup="$endpoint_config.bak-endpoint-$(date +%Y%m%d%H%M%S)"
  cp -p "$endpoint_config" "$endpoint_backup"
  endpoint_tmp="$(mktemp "${TMPDIR:-$PREFIX/tmp}/hermes-config.XXXXXX")"
  awk -v new_url="$endpoint_found" '
    !done && /^[[:space:]]*base_url:/ {
      sub(/base_url:.*/, "base_url: " new_url); done=1
    }
    { print }
  ' "$endpoint_config" > "$endpoint_tmp"
  cat "$endpoint_tmp" > "$endpoint_config"
  rm -f "$endpoint_tmp"
  printf 'base_url diarahkan ke endpoint lokal: %s -> %s\n' \
    "$endpoint_current" "$endpoint_found"
  printf 'Backup config: %s\n' "$endpoint_backup"
}


# Setup awal user baru (28 Des 2026): config segar hasil install bersih
# belum punya endpoint/model/API key, jadi user baru belum bisa chat.
# Sama seperti Hermes asli, konfigurasi pertama ditanyakan sekalian di
# akhir install: endpoint, API key, dan model wajib; Telegram (token +
# ID yang diizinkan) dan persona SOUL.md opsional. API key dan token
# TAMPIL di layar pas diketik (keputusan Amaan, biar tidak bingung) dan
# hanya disimpan di HP ini (~/.hermes/.env, mode 600). Config yang sudah
# terkonfigurasi tidak ditanya lagi. Non-interaktif: set
# HERMES_SETUP_ENDPOINT/HERMES_SETUP_API_KEY/HERMES_SETUP_MODEL (plus
# HERMES_SETUP_TELEGRAM_TOKEN/HERMES_SETUP_TELEGRAM_ALLOWED/
# HERMES_SETUP_PERSONA bila mau), atau HERMES_SETUP_SKIP=1 untuk melewati.
setup_env_set() {
  setup_env_file="$1"; setup_env_key="$2"; setup_env_value="$3"
  mkdir -p "$(dirname "$setup_env_file")" "${TMPDIR:-$PREFIX/tmp}"
  touch "$setup_env_file"
  setup_env_tmp="$(mktemp "${TMPDIR:-$PREFIX/tmp}/hermes-env.XXXXXX")"
  grep -v "^${setup_env_key}=" "$setup_env_file" > "$setup_env_tmp" || true
  printf '%s=%s\n' "$setup_env_key" "$setup_env_value" >> "$setup_env_tmp"
  cat "$setup_env_tmp" > "$setup_env_file"
  rm -f "$setup_env_tmp"
  chmod 600 "$setup_env_file" 2>/dev/null || true
}

setup_ask() {
  # setup_ask <variabel> <prompt> [default]; jawaban tampil di layar.
  setup_ask_var="$1"; setup_ask_prompt="$2"; setup_ask_default="${3:-}"
  if [ -n "$setup_ask_default" ]; then
    setup_ask_prompt="$setup_ask_prompt [$setup_ask_default]: "
  else
    setup_ask_prompt="$setup_ask_prompt: "
  fi
  printf '%s' "$setup_ask_prompt"
  if (exec 3</dev/tty) 2>/dev/null; then
    IFS= read -r setup_ask_value </dev/tty || return 1
  else
    IFS= read -r setup_ask_value || return 1
  fi
  [ -n "$setup_ask_value" ] || setup_ask_value="$setup_ask_default"
  printf -v "$setup_ask_var" '%s' "$setup_ask_value"
}

first_run_setup() {
  setup_home="${HERMES_HOME:-$HOME/.hermes}"
  setup_config="$setup_home/config.yaml"
  setup_env="$setup_home/.env"
  if [ "${HERMES_SETUP_SKIP:-0}" = 1 ]; then
    printf 'Setup awal dilewati (HERMES_SETUP_SKIP=1). Jalankan hermes setup nanti.\n'
    return 0
  fi
  if [ -f "$setup_config" ] &&
     grep -Eq '^[[:space:]]*base_url:[[:space:]]*[^[:space:]]' "$setup_config" &&
     grep -Eq '^[[:space:]]*default:[[:space:]]*[^[:space:]]' "$setup_config" &&
     { grep -Eq '^[[:space:]]*api_key' "$setup_config" ||
       { [ -f "$setup_env" ] && grep -Eq '^[A-Z_]*API_KEY=.+' "$setup_env"; }; }; then
    printf 'Hermes sudah terkonfigurasi; setup awal tidak ditanya lagi.\n'
    return 0
  fi
  setup_endpoint="${HERMES_SETUP_ENDPOINT:-}"
  setup_api_key="${HERMES_SETUP_API_KEY:-}"
  setup_model="${HERMES_SETUP_MODEL:-}"
  setup_tg_token="${HERMES_SETUP_TELEGRAM_TOKEN:-}"
  setup_tg_allowed="${HERMES_SETUP_TELEGRAM_ALLOWED:-}"
  setup_persona="${HERMES_SETUP_PERSONA:-}"
  if [ -z "$setup_endpoint" ] || [ -z "$setup_api_key" ] || [ -z "$setup_model" ]; then
    if ! (exec 3</dev/tty) 2>/dev/null && [ ! -t 0 ]; then
      printf 'Hermes belum terkonfigurasi dan tidak ada terminal untuk bertanya.\n' >&2
      printf 'Jalankan hermes setup, atau ulangi installer dengan HERMES_SETUP_ENDPOINT, HERMES_SETUP_API_KEY, dan HERMES_SETUP_MODEL.\n' >&2
      return 0
    fi
    printf '\nSetup awal Hermes — tiga hal wajib, sisanya opsional.\n'
    printf 'API key dan token tampil di layar pas diketik, disimpan hanya di HP ini.\n'
    while [ -z "$setup_endpoint" ]; do
      setup_ask setup_endpoint 'Endpoint provider (contoh https://api.openai.com/v1)' || return 0
    done
    while [ -z "$setup_api_key" ]; do
      setup_ask setup_api_key 'API key provider' || return 0
    done
    while [ -z "$setup_model" ]; do
      setup_ask setup_model 'Model' 'auto' || return 0
    done
    if [ -z "$setup_tg_token" ]; then
      setup_ask setup_want_tg 'Pakai Telegram? (y/N)' 'N' || setup_want_tg=N
      case "$setup_want_tg" in
        y|Y|ya|Ya|YA)
          setup_ask setup_tg_token 'Token bot Telegram' || setup_tg_token=''
          if [ -n "$setup_tg_token" ]; then
            setup_ask setup_tg_allowed 'ID Telegram yang diizinkan (kosongkan bila belum tahu)' || setup_tg_allowed=''
          fi
          ;;
      esac
    fi
    if [ -z "$setup_persona" ]; then
      setup_ask setup_want_persona 'Atur persona agent sekarang? (y/N)' 'N' || setup_want_persona=N
      case "$setup_want_persona" in
        y|Y|ya|Ya|YA)
          setup_ask setup_persona 'Persona (sifat dan cara ngomong, satu kalimat)' || setup_persona=''
          ;;
      esac
    fi
  fi
  mkdir -p "$setup_home"
  hermes config set model.provider custom </dev/null
  hermes config set model.default "$setup_model" </dev/null
  hermes config set model.base_url "$setup_endpoint" </dev/null
  hermes config set model.api_key_env HERMES_API_KEY </dev/null
  setup_env_set "$setup_env" HERMES_API_KEY "$setup_api_key"
  if [ -n "$setup_tg_token" ]; then
    setup_env_set "$setup_env" TELEGRAM_BOT_TOKEN "$setup_tg_token"
    [ -z "$setup_tg_allowed" ] ||
      setup_env_set "$setup_env" TELEGRAM_ALLOWED_USERS "$setup_tg_allowed"
  fi
  if [ -n "$setup_persona" ]; then
    if [ -f "$setup_home/SOUL.md" ]; then
      cp -p "$setup_home/SOUL.md" "$setup_home/SOUL.md.bak-setup-$(date +%Y%m%d%H%M%S)"
    fi
    printf '%s\n' "$setup_persona" > "$setup_home/SOUL.md"
  fi
  printf 'Setup awal selesai: endpoint %s, model %s' "$setup_endpoint" "$setup_model"
  [ -z "$setup_tg_token" ] || printf ', Telegram terkonfigurasi'
  [ -z "$setup_persona" ] || printf ', persona tersimpan di SOUL.md'
  printf '.\n'
}


# Identitas hermes-agent-android (28 Des 2026): tampilan baru tanpa
# meninggalkan ciri khas Hermes Agent, dengan identitas sendiri —
# warna web landing sendiri: cokelat hitam, krem, oranye;
# susunan khas Termux, bukan layout web persis.
# Dipasang sebagai skin resmi Hermes (~/.hermes/skins/) dan diaktifkan
# lewat display.skin, jadi tampil saat `hermes` jalan dan di setup.
# Ganti skin kapan saja dengan /skin; lewati pemasangan identitas ini
# dengan HERMES_SKIN_SKIP=1. Salinan sumber: assets/hermes-agent-android-skin.yaml
apply_identity_skin() {
  if [ "${HERMES_SKIN_SKIP:-0}" = 1 ]; then
    printf 'Identitas hermes-agent-android dilewati (HERMES_SKIN_SKIP=1).\n'
    return 0
  fi
  skin_home="${HERMES_HOME:-$HOME/.hermes}"
  skin_file="$skin_home/skins/hermes-agent-android.yaml"
  mkdir -p "$skin_home/skins"
  if [ -f "$skin_file" ] && [ ! -f "$skin_file.bak-identitas" ]; then
    cp -p "$skin_file" "$skin_file.bak-identitas" 2>/dev/null || true
  fi
  cat > "$skin_file" <<'HERMES_SKIN_EOF'
# Identitas hermes-agent-android (28 Des 2026).
# Warna dan rasa diambil dari web landing-nya sendiri: cokelat hitam
# #14110c, teks krem #eeeade, aksen oranye #e4572e, kartu hitam #0c0b07.
# Susunannya khas agent CLI di Termux (banner besar, panel padat
# tools/skills, status ringkas, prompt berbingkai), bukan meniru layout
# web persis dan kalimatnya disesuaikan sesi Termux.
# Dipasang installer ke ~/.hermes/skins/hermes-agent-android.yaml dan
# diaktifkan lewat display.skin. Ganti skin kapan saja dengan /skin.
name: hermes-agent-android
description: "hermes-agent-android — cokelat hitam, krem, oranye, dibuat oleh Amaan31"
colors:
  banner_border: "#e4572e"
  banner_title: "#eeeade"
  banner_accent: "#e4572e"
  banner_dim: "#a99a83"
  banner_text: "#eeeade"
  ui_accent: "#e4572e"
  ui_label: "#e4572e"
  ui_ok: "#e4572e"
  ui_error: "#e4572e"
  ui_warn: "#e4572e"
  prompt: "#eeeade"
  input_rule: "#e4572e"
  response_border: "#e4572e"
  status_bar_bg: "#14110c"
  status_bar_text: "#c9bda6"
  status_bar_strong: "#eeeade"
  status_bar_dim: "#a99a83"
  status_bar_good: "#e4572e"
  status_bar_warn: "#e4572e"
  status_bar_bad: "#e4572e"
  status_bar_critical: "#e4572e"
  session_label: "#eeeade"
  session_border: "#2e2822"
  completion_menu_bg: "#0c0b07"
  completion_menu_current_bg: "#19160f"
  selection_bg: "#2e2822"
  shell_dollar: "#e4572e"
  voice_status_bg: "#14110c"
branding:
  agent_name: "hermes_agent · android"
  welcome: "Selamat datang, mau kerja apa hari ini? Utusan digital, tinggal di HP-mu · dibuat oleh Amaan31. Ketik pesanmu atau /help untuk perintah."
  goodbye: "Sampai jumpa! hermes_"
  response_label: " hermes_ "
  prompt_symbol: ">"
  help_header: "[+] Perintah yang tersedia"
tool_prefix: "┊"
banner_logo: |-
  [bold #eeeade]██   ██ ███████ ██████  ██   ██ ███████  ██████[/]
  [bold #eeeade]██   ██ ██      ██   ██ ███ ███ ██      ██[/]
  [bold #eeeade]███████ █████   ██████  ██ █ ██ █████    █████[/]
  [bold #eeeade]██   ██ ██      ██  ██  ██   ██ ██           ██[/]
  [bold #eeeade]██   ██ ███████ ██   ██ ██   ██ ███████ ██████[/][bold #e4572e]_[/]
  [bold #e4572e]A  N  D  R  O  I  D[/]  [#a99a83]utusan digital, tinggal di HP-mu[/]
  [#a99a83]dibuat oleh Amaan31 · aarch64[/]
banner_hero: |-
  [bold #eeeade]██      ██[/]
  [bold #eeeade]██      ██[/]
  [bold #eeeade]██████████[/]
  [bold #eeeade]██      ██[/]
  [bold #eeeade]██      ██[/][bold #e4572e]_[/]
  [#eeeade]hermes[/][#e4572e]_[/][#eeeade]agent[/]
  [#a99a83]android · aarch64[/]
HERMES_SKIN_EOF
  hermes config set display.skin hermes-agent-android </dev/null
  printf 'Identitas hermes-agent-android aktif (skin cokelat hitam, krem, oranye).\n'
}

# Portrait HP (28 Des 2026): upstream memaksa banner ringkas di Termux
# (fast CLI compact + ambang 80/95 kolom), jadi banner besar dan panel
# tidak pernah tampil di HP portrait (~56 kolom). Patch idempoten ke
# file terpasang: compact hanya bila <50 kolom, banner logo 47 kolom
# tampil >=50, panel ditumpuk satu kolom di <80 (hero duplikat dibuang,
# tools dibatasi 5 toolset). Backup .bak-portrait; pola tidak ketemu
# (upstream berubah) hanya diperingatkan, install tidak digagalkan.
apply_portrait_banner() {
  if [ "${HERMES_SKIN_SKIP:-0}" = 1 ]; then
    return 0
  fi
  portrait_py="$PREFIX/lib/hermes-agent/venv/bin/python"
  [ -x "$portrait_py" ] || portrait_py="$(command -v python3 || true)"
  if [ -z "$portrait_py" ]; then
    printf 'Banner portrait dilewati: python tidak ketemu.\n' >&2
    return 0
  fi
  HERMES_PREFIX="$PREFIX" "$portrait_py" - <<'HERMES_PORTRAIT_EOF' || printf 'Banner portrait gagal dipatch; tampilan ringkas tetap jalan.\n' >&2
import os, pathlib, shutil
base = pathlib.Path(os.environ["HERMES_PREFIX"]) / "lib/hermes-agent/app/hermes_cli"
def patch(name, pairs):
    path = base / name
    if not path.exists():
        print(f"banner portrait: {name} tidak ada, dilewati"); return
    s = path.read_text(); orig = s
    for old, new in pairs:
        if new in s: continue
        if old not in s:
            print(f"banner portrait: pola tidak ketemu di {name}: {old[:60]}"); continue
        s = s.replace(old, new, 1)
    if s != orig:
        bak = path.with_suffix(path.suffix + ".bak-portrait")
        if not bak.exists(): shutil.copy2(path, bak)
        path.write_text(s); print(f"banner portrait: {name} dipatch")
patch("main.py", [(
    "            args.compact = True\n",
    "            args.compact = shutil.get_terminal_size().columns < 50  # portrait HP: banner besar (hermes-agent-android)\n")])
patch("cli_info_mixin.py", [(
    "if cli.compact or shutil.get_terminal_size().columns < 80 or (store is not None and inventory is None):",
    "if cli.compact or shutil.get_terminal_size().columns < 50:  # portrait HP: banner besar tetap tampil (hermes-agent-android)")])
patch("banner.py", [
    ("if shutil.get_terminal_size().columns >= 95:",
     "if shutil.get_terminal_size().columns >= 50:  # portrait HP (hermes-agent-android)"),
    ("right_col_width = max(int(shutil.get_terminal_size().columns * 0.6) - 10, 30)",
     "right_col_width = max(shutil.get_terminal_size().columns - 16, 30) if shutil.get_terminal_size().columns < 80 else max(int(shutil.get_terminal_size().columns * 0.6) - 10, 30)"),
    ("""    layout_table = Table.grid(padding=(0, 2))
    layout_table.add_column("left", justify="left")
    layout_table.add_column("right", justify="left")
    layout_table.add_row("\\n".join(left_lines), "\\n".join(right_lines))""",
     """    if shutil.get_terminal_size().columns < 80:
        # Portrait HP: panel satu kolom ditumpuk (hermes-agent-android).
        layout_table = Table.grid(padding=(0, 2))
        layout_table.add_column("portrait", justify="left")
        _skills_at = next((i for i, l in enumerate(right_lines) if "Available Skills" in l), len(right_lines))
        layout_table.add_row("\\n".join(left_lines[3:]))
        layout_table.add_row("\\n".join(right_lines[:6] + right_lines[max(_skills_at - 1, 6):]))
    else:
        layout_table = Table.grid(padding=(0, 2))
        layout_table.add_column("left", justify="left")
        layout_table.add_column("right", justify="left")
        layout_table.add_row("\\n".join(left_lines), "\\n".join(right_lines))"""),
])
print("Banner portrait HP aktif (banner besar + panel satu kolom).")
HERMES_PORTRAIT_EOF
}

# Jalur root/su (28 Des 2026): installer lewat su/root bisa gagal DNS total
# karena resolver Android menolak konteks su, padahal Termux asli sehat.
# Diuji di awal install; bila gagal, nameserver publik ditulis ke
# resolv.conf Termux (backup dulu). Idempoten, DNS sehat tidak diubah.
dns_resolves() {
  curl -s -o /dev/null --connect-timeout 4 --max-time 8 \
    https://packages.termux.dev/ 2>/dev/null
}
ensure_dns() {
  dns_resolves && return 0
  printf 'DNS tidak bisa me-resolve dari konteks ini (uid %s); memperbaiki resolver...\n' "$(id -u 2>/dev/null || printf '?')"
  resolv_conf="$PREFIX/etc/resolv.conf"
  mkdir -p "$PREFIX/etc"
  if [ -f "$resolv_conf" ] && [ ! -f "$resolv_conf.hermes-backup" ]; then
    cp -p "$resolv_conf" "$resolv_conf.hermes-backup" 2>/dev/null || true
  fi
  printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$resolv_conf" 2>/dev/null || true
  if dns_resolves; then printf 'DNS sekarang bisa me-resolve.\n';
  else printf 'DNS masih gagal; jalankan dari aplikasi Termux biasa bila berlanjut.\n' >&2; fi
}

[ "${PREFIX:-}" = "$EXPECTED_PREFIX" ] || fail "run this inside the official Termux app"
[ "$(dpkg --print-architecture 2>/dev/null || true)" = aarch64 ] || \
  fail "only Termux aarch64 is currently supported"
case "$RECOVERY_MAX_TOKENS" in
  ''|*[!0-9]*) fail "HERMES_RECOVERY_MAX_TOKENS must be a positive integer";;
esac
[ "$RECOVERY_MAX_TOKENS" -gt 0 ] || fail "HERMES_RECOVERY_MAX_TOKENS must be positive"

mkdir -p "${TMPDIR:-$PREFIX/tmp}" "$HOME/.hermes/logs"
export DEBIAN_FRONTEND=noninteractive TERMUX_PKG_NO_MIRROR_SELECT=1
ensure_dns

# Clear only interrupted package transactions before asking APT to simulate
# repository consistency. Otherwise an unpacked +termux1 can make an unrelated
# ncurses simulation fail and be mistaken for mirror skew.
remove_incomplete_package hermes-agent Hermes
remove_incomplete_package python3.13 python3.13


# Konsolidasi sumber APT duplikat repo ini SEBELUM apt-get pertama:
# entri lama (mis. hermes-agent.list manual) yang menunjuk repo sama dengan
# signed-by berbeda membuat apt-get update pertama gagal konflik Signed-By,
# sebelum setup_apt_repo.sh sempat jalan. Logika sama dengan setup script.
consolidate_old_apt_sources() {
  repo_marker="amaan31.github.io/hermesagent-android"
  apt_base_url="${HERMES_APT_URL:-https://amaan31.github.io/hermesagent-android}"
  sources_dir="$PREFIX/etc/apt/sources.list.d"
  mkdir -p "$sources_dir"
  for file in "$PREFIX/etc/apt/sources.list" "$sources_dir"/*.list; do
    [ -f "$file" ] || continue
    grep -qF -e "$repo_marker" -e "$apt_base_url" "$file" 2>/dev/null || continue
    tmp="$(mktemp "${TMPDIR:-$PREFIX/tmp}/hermes-sources.XXXXXX")"
    grep -vF -e "$repo_marker" -e "$apt_base_url" "$file" > "$tmp" || true
    if grep -q '[^[:space:]#]' "$tmp"; then mv -f "$tmp" "$file";
    else rm -f "$tmp" "$file"; fi
    echo "Consolidated duplicate APT source before first apt-get: $file"
  done
  for file in "$sources_dir"/*.sources; do
    [ -f "$file" ] || continue
    grep -qF -e "$repo_marker" -e "$apt_base_url" "$file" 2>/dev/null || continue
    tmp="$(mktemp "${TMPDIR:-$PREFIX/tmp}/hermes-sources.XXXXXX")"
    awk -v marker="$repo_marker" -v url="$apt_base_url" \
      'BEGIN { RS = ""; ORS = "\n\n" } index($0, marker) == 0 && index($0, url) == 0 { print }' \
      "$file" > "$tmp"
    if grep -q '[^[:space:]#]' "$tmp"; then mv -f "$tmp" "$file";
    else rm -f "$tmp" "$file"; fi
    echo "Consolidated duplicate APT source before first apt-get: $file"
  done
}

consolidate_old_apt_sources

step "Checking official Termux package consistency"
base_ok=true
apt-get -o Acquire::Retries=4 -o APT::Update::Error-Mode=any update </dev/null >/dev/null 2>&1 || base_ok=false
apt-get -s install ncurses ncurses-ui-libs </dev/null >/dev/null 2>&1 || base_ok=false
if ! $base_ok; then
  backup="$PREFIX/etc/apt/sources.list.hermes-recovery-$(date -u +%Y%m%dT%H%M%SZ).bak"
  [ ! -f "$PREFIX/etc/apt/sources.list" ] || cp -p "$PREFIX/etc/apt/sources.list" "$backup"
  printf '%s\n' "$PRIMARY_SOURCE" > "$PREFIX/etc/apt/sources.list"
  printf 'Termux mirror package skew detected; switched main repository to the official primary.\n'
  [ ! -f "$backup" ] || printf 'Previous source list saved at %s\n' "$backup"
  apt-get -o Acquire::Retries=5 -o APT::Update::Error-Mode=any update </dev/null
  apt-get -o Acquire::Retries=5 dist-upgrade -y </dev/null
fi

# GnuPG declares unversioned crypto-library dependencies. A selective install
# can otherwise retain an older libgcrypt that current gpg refuses at runtime.
# Update this small dependency set explicitly without replacing system Python.
step "Preparing the system GnuPG runtime"
apt-get -o Acquire::Retries=5 --no-remove install -y gnupg libgcrypt libgpg-error </dev/null
gpg --batch --version >/dev/null

step "Enabling the signed Hermes/Termux package repository"
setup_script="$(mktemp "${TMPDIR:-$PREFIX/tmp}/hermes-apt-setup.XXXXXX")"
curl -fsSL --retry 6 --retry-all-errors \
  https://raw.githubusercontent.com/Amaan31/hermesagent-android/main/scripts/setup_apt_repo.sh \
  -o "$setup_script"
bash "$setup_script" </dev/null
rm -f "$setup_script"

step "Installing the latest verified Hermes Agent package"
installed="$(dpkg-query -W -f='${Version}' hermes-agent 2>/dev/null || true)"
installed_status="$(package_status hermes-agent)"
if [ "$installed_status" != installed ] || [ -z "$installed" ] || \
  ! dpkg --compare-versions "$installed" ge "$MIN_PACKAGE_VERSION"; then
  package_file="$(download_verified_package)"

  # Incomplete transactions were cleared above. A configured old package
  # upgrades directly, retaining dpkg's ownership and maintainer-script rules.
  # New bundles are self-contained; older packages may declare dependencies.
  package_deps="$(dpkg-deb -f "$package_file" Depends)"
  if [ -n "$package_deps" ]; then
    apt-get \
      -o Acquire::Retries=8 \
      -o Acquire::http::Timeout=45 \
      -o Acquire::https::Timeout=45 \
      satisfy -y "$package_deps" </dev/null
  fi
  dpkg --force-not-root --force-script-chrootless --install "$package_file" </dev/null
  dpkg --force-not-root --force-script-chrootless --configure -a </dev/null
  rm -f \
    "$package_file" \
    "$package_file.part" \
    "$PREFIX/var/cache/apt/archives/partial/$PACKAGE_FILENAME" \
    "${XDG_CACHE_HOME:-$HOME/.cache}/hermes-recovery/hermes-agent_0.20.6+termux1_aarch64.deb" \
    "${XDG_CACHE_HOME:-$HOME/.cache}/hermes-recovery/hermes-agent_0.20.6+termux1_aarch64.deb.part" \
    "$PREFIX/var/cache/apt/archives/partial/hermes-agent_0.20.6+termux1_aarch64.deb" \
    "${XDG_CACHE_HOME:-$HOME/.cache}/hermes-recovery/hermes-agent_0.20.6+termux2_aarch64.deb" \
    "${XDG_CACHE_HOME:-$HOME/.cache}/hermes-recovery/hermes-agent_0.20.6+termux2_aarch64.deb.part" \
    "$PREFIX/var/cache/apt/archives/partial/hermes-agent_0.20.6+termux2_aarch64.deb"
else
  printf 'hermes-agent %s is already installed.\n' "$installed"
fi
installed="$(dpkg-query -W -f='${Version}' hermes-agent)"
if ! dpkg --compare-versions "$installed" ge "$MIN_PACKAGE_VERSION"; then
  fail "repository returned hermes-agent $installed; expected at least $MIN_PACKAGE_VERSION"
fi
hash -r

step "Preserving configuration and applying the affordable OpenRouter output cap"
hermes config migrate </dev/null >/dev/null 2>&1 || true
hermes config set model.max_tokens "$RECOVERY_MAX_TOKENS" </dev/null

step "Setup awal Hermes"
first_run_setup

step "Memasang identitas hermes-agent-android"
apply_identity_skin
apply_portrait_banner

step "Memastikan endpoint Hermes terjangkau dari Termux"
configure_reachable_endpoint

step "Verifying APT-managed update behavior"
version_output="$(hermes --version)"
printf '%s\n' "$version_output"
grep -Fx apt "$PREFIX/lib/hermes-agent/app/.install_method" >/dev/null
update_log="${TMPDIR:-$PREFIX/tmp}/hermes-apt-update-check.$$"
if hermes update >"$update_log" 2>&1; then
  rm -f "$update_log"
  fail "APT-managed hermes update unexpectedly tried to mutate its package"
else
  update_status=$?
fi
[ "$update_status" -eq 2 ] || {
  cat "$update_log" >&2
  rm -f "$update_log"
  fail "Hermes updater exited $update_status; expected the APT refusal status 2"
}
grep -F 'pkg upgrade hermes-agent' "$update_log" >/dev/null || {
  cat "$update_log" >&2
  rm -f "$update_log"
  fail "Hermes did not report the APT upgrade path"
}
rm -f "$update_log"

step "Restarting the gateway with one managed command"
timeout 20s hermes gateway stop >/dev/null 2>&1 || true
if ! timeout 30s hermes gateway start; then
  gateway_log="$HOME/.hermes/logs/gateway.log"
  nohup hermes gateway run >>"$gateway_log" 2>&1 </dev/null &
  gateway_pid=$!
  sleep 5
  kill -0 "$gateway_pid" 2>/dev/null || {
    tail -n 80 "$gateway_log" >&2 || true
    fail "gateway failed to start"
  }
  printf 'Gateway started in fallback mode as PID %s; log: %s\n' "$gateway_pid" "$gateway_log"
else
  hermes gateway status || true
fi

printf '\nHermes recovery complete. Package: %s; model.max_tokens: %s\n' \
  "$installed" "$RECOVERY_MAX_TOKENS"
