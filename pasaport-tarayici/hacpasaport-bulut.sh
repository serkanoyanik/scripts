#!/bin/bash
# HacPasaport Kurulum ve Yönetim Betiği
# Kurumsal mağaza gömülü terminali ve etkileşimli terminal ile uyumludur.

set -euo pipefail

# --- YAPILANDIRMA VE İNDİRME KAYNAKLARI ---
# Paylaşım linkleri
DIYANET_URL="https://bulut.diyanet.gov.tr/index.php/s/27rzokaxCXN6ywn/download"
GITHUB_URL="https://github.com/serkanoyanik/pasaport-tarayici/releases/download/v1/HacPasaport.zip"
GDRIVE_FILE_ID="18_0iToCNeBwez31ZrfTdkvot6It2dIaL"

# İsteğe bağlı SHA256 bütünlük doğrulaması (boş bırakılırsa atlanır)
EXPECTED_SHA256=""

DESKTOP_FILE_NAME="Pasaport-Tarayici.desktop"
PROGRESS_WIDTH=40
CREDIT="serkanoyanik"
PROGRESS_TH=(8 17 25 33 42 50 58 67 75 83 92 100)

# --- RENKLİ ÇIKTILAR ---
if [ -t 1 ]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    BLUE='\033[0;34m'
    YELLOW='\033[1;33m'
    NC='\033[0m'
else
    RED=''
    GREEN=''
    BLUE=''
    YELLOW=''
    NC=''
fi

log()  { echo -e "${BLUE}[BİLGİ]${NC} $1"; }
warn() { echo -e "${YELLOW}[UYARI]${NC} $1"; }
err()  { echo -e "${RED}[HATA]${NC} $1" >&2; }

# --- GEÇİCİ KAYNAK VE SÜREÇ TEMİZLİĞİ ---
ACTIVE_CURL_PID=""
ACTIVE_PART_FILE=""
STAGE_DIR=""
TMP_LOCAL_COPY=""

cleanup() {
    if [ -n "$ACTIVE_CURL_PID" ] && kill -0 "$ACTIVE_CURL_PID" 2>/dev/null; then
        kill "$ACTIVE_CURL_PID" 2>/dev/null || true
        wait "$ACTIVE_CURL_PID" 2>/dev/null || true
    fi
    if [ -n "$ACTIVE_PART_FILE" ] && [ -e "$ACTIVE_PART_FILE" ]; then
        rm -f "$ACTIVE_PART_FILE"
    fi
    if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
        rm -rf "$STAGE_DIR"
    fi
    if [ -n "$TMP_LOCAL_COPY" ] && [ -e "$TMP_LOCAL_COPY" ]; then
        rm -f "$TMP_LOCAL_COPY"
    fi
}
trap cleanup EXIT INT TERM

# --- YARDIM ---
show_help() {
    cat <<'EOF'
Kullanım: ./hacpasaport-bulut.sh [SEÇENEKLER]

Seçenekler:
  --no-hardware, --test      Donanım (Canon LiDE) kontrolünü atlar
  --local-zip <dosya.zip>    İndirme yapmadan yerel ZIP dosyası ile kurulum yapar
  --source <kaynak>          Yalnızca belirtilen kaynağı dener:
                             diyanet | github | gdrive
  --url <URL>                Doğrudan belirtilen URL üzerinden indirir
  --system-install           Eksik sistem paketlerini apt-get (sudo) ile kurar
                             (root veya parolasız sudo varsa varsayılan aktiftir)
  --no-system-install        Eksik sistem paketlerini kurmaz, yalnızca uyarır
  --user <kullanıcı>         Kurulumun yapılacağı kullanıcıyı belirler
  --force                    Önbellekteki ZIP'i ve mevcut kurulumu yeniler
  --uninstall                HacPasaport kurulumunu ve kısayolları kaldırır
  -h, --help                 Bu yardım mesajını gösterir
EOF
}

# --- PARAMETRE AYRIŞTIRMA ---
TEST_MODE=0
UNINSTALL=0
SYSTEM_INSTALL=1
SYSTEM_INSTALL_EXPLICIT=0
FORCE=0
LOCAL_ZIP=""
SOURCE_FILTER=""
CUSTOM_URL=""
TARGET_USER_ARG=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --test|--no-hardware)
            TEST_MODE=1
            ;;
        --uninstall)
            UNINSTALL=1
            ;;
        --system-install)
            SYSTEM_INSTALL=1
            SYSTEM_INSTALL_EXPLICIT=1
            ;;
        --no-system-install)
            SYSTEM_INSTALL=0
            SYSTEM_INSTALL_EXPLICIT=0
            ;;
        --force)
            FORCE=1
            ;;
        --local-zip)
            [ "$#" -ge 2 ] || { err "--local-zip parametresi bir dosya yolu gerektirir."; exit 1; }
            LOCAL_ZIP="$2"
            shift
            ;;
        --source)
            [ "$#" -ge 2 ] || { err "--source parametresi bir değer gerektirir (diyanet|github|gdrive)."; exit 1; }
            SOURCE_FILTER="$2"
            shift
            ;;
        --url)
            [ "$#" -ge 2 ] || { err "--url parametresi bir adres gerektirir."; exit 1; }
            CUSTOM_URL="$2"
            shift
            ;;
        --user)
            [ "$#" -ge 2 ] || { err "--user parametresi bir kullanıcı adı gerektirir."; exit 1; }
            TARGET_USER_ARG="$2"
            shift
            ;;
        -h|--help)
            show_help
            exit 0
            ;;
        *)
            err "Bilinmeyen parametre: $1"
            show_help >&2
            exit 1
            ;;
    esac
    shift
done

if [ -n "$SOURCE_FILTER" ]; then
    case "$SOURCE_FILTER" in
        diyanet|github|gdrive) ;;
        *)
            err "Geçersiz --source değeri: $SOURCE_FILTER (diyanet|github|gdrive olmalı)"
            exit 1
            ;;
    esac
fi

if [ -n "$LOCAL_ZIP" ]; then
    if [ ! -f "$LOCAL_ZIP" ]; then
        err "Belirtilen yerel ZIP dosyası bulunamadı: $LOCAL_ZIP"
        exit 1
    fi
    LOCAL_ZIP="$(cd "$(dirname "$LOCAL_ZIP")" && pwd)/$(basename "$LOCAL_ZIP")"
fi

# --- HEDEF KULLANICI VE SAHİPLİK YÖNETİMİ ---
TARGET_USER=""
TARGET_GROUP=""
TARGET_HOME=""
TARGET_UID=""

resolve_target_user() {
    if [ -n "$TARGET_USER_ARG" ]; then
        if ! id "$TARGET_USER_ARG" >/dev/null 2>&1; then
            err "Belirtilen kullanıcı sistemde bulunamadı: $TARGET_USER_ARG"
            exit 1
        fi
        TARGET_USER="$TARGET_USER_ARG"
    elif [ "$EUID" -eq 0 ]; then
        if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
            TARGET_USER="$SUDO_USER"
        elif [ -n "${PKEXEC_UID:-}" ] && [ "$PKEXEC_UID" != "0" ]; then
            TARGET_USER="$(getent passwd "$PKEXEC_UID" | cut -d: -f1 || true)"
            if [ -z "$TARGET_USER" ]; then
                err "PKEXEC_UID ($PKEXEC_UID) için kullanıcı bulunamadı."
                exit 1
            fi
        else
            err "Betik doğrudan root olarak çalıştırıldığında hedef kullanıcı belirtilmelidir."
            err "Kullanım: sudo $0 --user <kullanıcı_adı> [--system-install]"
            exit 1
        fi
    else
        TARGET_USER="$(id -un)"
    fi

    if [ "$TARGET_USER" = "root" ]; then
        err "HacPasaport root kullanıcısının ev dizinine kurulmaz. Lütfen normal bir kullanıcı belirtin (--user)."
        exit 1
    fi

    TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
    TARGET_GROUP="$(id -gn "$TARGET_USER")"
    TARGET_UID="$(id -u "$TARGET_USER")"

    if [ -z "$TARGET_HOME" ] || [ ! -d "$TARGET_HOME" ] || [ "$TARGET_HOME" = "/root" ]; then
        err "Geçerli bir kullanıcı ev dizini bulunamadı: $TARGET_USER ($TARGET_HOME)"
        exit 1
    fi
}

run_as_target() {
    if [ "$EUID" -eq 0 ] && [ "$TARGET_USER" != "root" ]; then
        if command -v runuser >/dev/null 2>&1; then
            runuser -u "$TARGET_USER" -- "$@"
        else
            local cmd_str=""
            local arg
            for arg in "$@"; do
                cmd_str+=" $(printf '%q' "$arg")"
            done
            su -s /bin/bash "$TARGET_USER" -c "${cmd_str# }"
        fi
    else
        "$@"
    fi
}

fix_ownership() {
    if [ "$EUID" -ne 0 ]; then
        return 0
    fi
    local targets=(
        "$APP_DIR"
        "$TARGET_HOME/.local/share/applications/$DESKTOP_FILE_NAME"
        "$TARGET_HOME/Masaüstü/$DESKTOP_FILE_NAME"
        "$TARGET_HOME/Desktop/$DESKTOP_FILE_NAME"
    )
    local p
    for p in "${targets[@]}"; do
        if [ -e "$p" ]; then
            chown -R "$TARGET_USER:$TARGET_GROUP" "$p"
        fi
    done
    if [ -f "$ZIP_FILE" ]; then
        chown "$TARGET_USER:$TARGET_GROUP" "$ZIP_FILE"
    fi
    for p in "$TARGET_HOME/.local" "$TARGET_HOME/.local/share" "$TARGET_HOME/.local/share/applications"; do
        if [ -d "$p" ]; then
            chown "$TARGET_USER:$TARGET_GROUP" "$p"
        fi
    done
}

resolve_target_user
APP_DIR="$TARGET_HOME/HacPasaport"
ZIP_FILE="$TARGET_HOME/HacPasaport_Kurulum.zip"

# --- KALDIRMA (UNINSTALL) İŞLEMİ ---
if [ "$UNINSTALL" -eq 1 ]; then
    log "Kaldırma işlemi başlatılıyor (Kullanıcı: $TARGET_USER)..."
    rm -rf "$APP_DIR"
    rm -f "$ZIP_FILE"
    rm -f "$TARGET_HOME/.local/share/applications/$DESKTOP_FILE_NAME"
    rm -f "$TARGET_HOME/Masaüstü/$DESKTOP_FILE_NAME" "$TARGET_HOME/Desktop/$DESKTOP_FILE_NAME"
    log "HacPasaport sistemden başarıyla kaldırıldı."
    exit 0
fi

# --- SİSTEM PAKET KONTROLÜ VE KURULUMU ---
SYSTEM_PACKAGES=(
    sane-utils
    libsane1
    tesseract-ocr
    tesseract-ocr-eng
    pcscd
    libpcsclite1
    libccid
    libacsccid1
    usbutils
    curl
    unzip
)

_warn_missing_packages() {
    local reason="$1"
    shift
    local -a missing_pkgs=("$@")
    warn "$reason: ${missing_pkgs[*]}"
    warn "Kurulum için şu komutu çalıştırabilirsiniz:"
    warn "  $0 --system-install"
    warn "veya: sudo apt-get install -y ${missing_pkgs[*]}"

    if ! command -v unzip >/dev/null 2>&1; then
        err "'unzip' komutu olmadan kurulum devam edemez. --system-install ile kurun."
        exit 1
    fi
    if [ -z "$LOCAL_ZIP" ] && ! command -v curl >/dev/null 2>&1; then
        if [ ! -s "$ZIP_FILE" ]; then
            err "'curl' komutu olmadan çevrimiçi indirme yapılamaz. --system-install veya --local-zip kullanın."
            exit 1
        fi
    fi
}

PACKAGES_CHECKED=0
ensure_system_packages() {
    if [ "$PACKAGES_CHECKED" -eq 1 ]; then
        return 0
    fi
    PACKAGES_CHECKED=1

    if ! command -v dpkg-query >/dev/null 2>&1; then
        warn "dpkg-query bulunamadı, sistem paket kontrolü atlanıyor."
        return 0
    fi

    local missing=()
    local pkg
    for pkg in "${SYSTEM_PACKAGES[@]}"; do
        if ! dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -q "install ok installed"; then
            missing+=("$pkg")
        fi
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        log "Gerekli sistem paketlerinin tamamı kurulu."
        return 0
    fi

    if [ "$SYSTEM_INSTALL" -eq 0 ]; then
        _warn_missing_packages "Sistemde eksik paketler var" "${missing[@]}"
        return 0
    fi

    if [ "$EUID" -eq 0 ]; then
        log "Eksik sistem paketleri kuruluyor: ${missing[*]}"
        DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" </dev/null
        if command -v systemctl >/dev/null 2>&1; then
            systemctl enable pcscd >/dev/null 2>&1 || true
            systemctl restart pcscd >/dev/null 2>&1 || true
        fi
        log "Eksik sistem paketleri başarıyla kuruldu."
    elif command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        log "Eksik sistem paketleri kuruluyor (parolasız sudo): ${missing[*]}"
        sudo -n DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        sudo -n DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" </dev/null
        if command -v systemctl >/dev/null 2>&1; then
            sudo -n systemctl enable pcscd >/dev/null 2>&1 || true
            sudo -n systemctl restart pcscd >/dev/null 2>&1 || true
        fi
        log "Eksik sistem paketleri başarıyla kuruldu."
    elif [ "$SYSTEM_INSTALL_EXPLICIT" -eq 1 ]; then
        if ! command -v sudo >/dev/null 2>&1; then
            err "sudo bulunamadı. Paket kurulumu için root olarak çalıştırın:"
            err "  su -c '$0 --system-install --user $TARGET_USER'"
            exit 1
        fi
        log "Eksik sistem paketleri kuruluyor: ${missing[*]}"
        log "Sistem paket kurulumu için sudo parolası gerekebilir..."
        if ! sudo -v; then
            err "sudo yetkisi alınamadı. Şu komutla çalıştırabilirsiniz:"
            err "  sudo $0 --system-install --user $TARGET_USER"
            exit 1
        fi
        sudo DEBIAN_FRONTEND=noninteractive apt-get update </dev/null
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" </dev/null
        if command -v systemctl >/dev/null 2>&1; then
            sudo systemctl enable pcscd >/dev/null 2>&1 || true
            sudo systemctl restart pcscd >/dev/null 2>&1 || true
        fi
        log "Eksik sistem paketleri başarıyla kuruldu."
    else
        _warn_missing_packages "Eksik paketler için parolasız sudo yetkisi yok" "${missing[@]}"
    fi
    return 0
}

# --- DONANIM KONTROLÜ ---
check_hardware() {
    if [ "$TEST_MODE" -eq 1 ]; then
        warn "TEST MODU: Donanım kontrolü atlandı (--no-hardware / --test)."
        return 0
    fi

    if ! command -v lsusb >/dev/null 2>&1; then
        if [ "$SYSTEM_INSTALL" -eq 1 ]; then
            ensure_system_packages
        fi
        if ! command -v lsusb >/dev/null 2>&1; then
            err "'lsusb' komutu bulunamadı (usbutils paketi eksik). --system-install ile kurabilirsiniz."
            exit 1
        fi
    fi

    log "Donanım kontrolü yapılıyor (Canon LiDE serisi pasaport okuyucu aranıyor)..."
    local detected=""
    detected="$(lsusb | grep -iE 'ID[[:space:]]+04a9:(1904|1905|1907|1909|190a|190e|190f|1912|1913|220d|220e|2213|221c|2220)\b|ID[[:space:]]+04a9:[0-9a-f]{4}.*(CanoScan|LiDE)' || true)"

    if [ -z "$detected" ]; then
        echo ""
        err "Sistemde pasaport okuyucu cihaz algılanmadı"
        warn "Pasaport okuyucu cihaz yoksa kuruluma gerek yok"
        echo ""
        exit 1
    fi

    log "Pasaport okuyucu donanım algılandı: $(echo "$detected" | head -n 1)"
}

# --- ESKİ /opt KURULUMU KONTROLÜ ---
LEGACY_OPT_FOUND=0
LEGACY_OPT_DIR="${HACPASAPORT_LEGACY_OPT_DIR:-/opt/HacPasaport}"
LEGACY_SYS_APPS_DIR="${HACPASAPORT_LEGACY_APPS_DIR:-/usr/share/applications}"
LEGACY_DESKTOP_FILES=()

check_legacy_opt_install() {
    LEGACY_OPT_FOUND=0
    LEGACY_DESKTOP_FILES=()

    if [ -d "$LEGACY_SYS_APPS_DIR" ]; then
        local df
        for df in "$LEGACY_SYS_APPS_DIR"/*.desktop; do
            [ -f "$df" ] || continue
            if grep -q '/opt/HacPasaport' "$df" 2>/dev/null; then
                LEGACY_DESKTOP_FILES+=("$df")
            fi
        done
    fi

    if [ -e "$LEGACY_OPT_DIR" ] || [ "${#LEGACY_DESKTOP_FILES[@]}" -gt 0 ]; then
        LEGACY_OPT_FOUND=1
        echo ""
        warn "====================================================================="
        warn "Eski sistem geneli HacPasaport kurulumu tespit edildi!"
        if [ -e "$LEGACY_OPT_DIR" ]; then
            warn "  - Eski dizin: $LEGACY_OPT_DIR"
        fi
        if [ "${#LEGACY_DESKTOP_FILES[@]}" -gt 0 ]; then
            warn "  - Eski kısayollar: ${LEGACY_DESKTOP_FILES[*]}"
        fi
        warn "Eski sistem kısayolları yeni ev dizini ($APP_DIR) kurulumuyla çakışabilir."
        warn "Yeni kurulum tamamlandıktan sonra eski kurulumu kaldırmanız önerilir:"
        if [ -e "$LEGACY_OPT_DIR" ]; then
            warn "  sudo rm -rf $LEGACY_OPT_DIR"
        fi
        if [ "${#LEGACY_DESKTOP_FILES[@]}" -gt 0 ]; then
            warn "  sudo rm -f ${LEGACY_DESKTOP_FILES[*]}"
        fi
        warn "====================================================================="
        echo ""
    fi
    return 0
}

# --- İNDİRME VE DOĞRULAMA YARDIMCILARI ---
is_placeholder_url() {
    local url="$1"
    case "$url" in
        *PAYLASIM_LINKI*|*KULLANICI/REPO*|*GOOGLE_DRIVE_FILE_ID*) return 0 ;;
        *) return 1 ;;
    esac
}

normalize_url() {
    local url="$1"
    if printf '%s' "$url" | grep -qE 'drive\.google\.com'; then
        local file_id=""
        file_id="$(printf '%s' "$url" | sed -nE 's#.*drive\.google\.com/file/d/([^/?#]+).*#\1#p')"
        if [ -z "$file_id" ]; then
            file_id="$(printf '%s' "$url" | sed -nE 's#.*[?&]id=([^&]+).*#\1#p')"
        fi
        if [ -n "$file_id" ]; then
            printf 'https://drive.usercontent.google.com/download?id=%s&export=download&confirm=t' "$file_id"
            return 0
        fi
    fi
    if printf '%s' "$url" | grep -qE '^https?://[^/]+(/index\.php)?/s/[A-Za-z0-9]+/?$'; then
        url="${url%/}/download"
    fi
    printf '%s' "$url"
}

get_remote_size() {
    local url="$1"
    local total=0
    total="$(curl -fsIL --connect-timeout 10 --max-time 20 "$url" 2>/dev/null | awk 'tolower($1)=="content-length:"{v=$2} END{gsub(/\r/,"",v); print v+0}' || true)"
    [ -n "$total" ] || total=0
    if [ "$total" -eq 0 ] 2>/dev/null; then
        total="$(curl -fsSL -D - --range 0-0 --connect-timeout 10 --max-time 20 "$url" -o /dev/null 2>/dev/null | awk 'tolower($1)=="content-range:"{sub(".*/","",$0); gsub(/[^0-9]/,"",$0); v=$0} END{print v+0}' || true)"
        [ -n "$total" ] || total=0
    fi
    printf '%s' "$total"
}

verify_zip_file() {
    local zfile="$1"
    if [ ! -s "$zfile" ]; then
        return 1
    fi
    if ! unzip -tq "$zfile" >/dev/null 2>&1; then
        err "ZIP dosyası bozuk veya geçersiz: $zfile"
        return 1
    fi
    if [ -n "$EXPECTED_SHA256" ]; then
        local actual_sha=""
        actual_sha="$(sha256sum "$zfile" | awk '{print tolower($1)}')"
        local expected_lower
        expected_lower="$(printf '%s' "$EXPECTED_SHA256" | tr '[:upper:]' '[:lower:]')"
        if [ "$actual_sha" != "$expected_lower" ]; then
            err "SHA256 doğrulaması başarısız! Beklenen: $expected_lower, Bulunan: $actual_sha"
            return 1
        fi
    fi
    return 0
}

format_bytes() {
    local bytes="$1"
    numfmt --to=iec "$bytes" 2>/dev/null || printf '%sB' "$bytes"
}

_progress_open_line() {
    local th="${PROGRESS_TH[$((line_idx-1))]}"
    target_filled=$(( th * PROGRESS_WIDTH / 100 ))
    [ "$target_filled" -gt "$PROGRESS_WIDTH" ] && target_filled="$PROGRESS_WIDTH"
    line_ch="${CREDIT:$((line_idx-1)):1}"
    letter_pos=$(( (RANDOM % PROGRESS_WIDTH) + 1 ))
    cur_col=0
    line_open=1
    printf 'İndiriliyor: |'
}

_progress_advance_cols() {
    local upto="$1"
    if [ "$upto" -gt "$PROGRESS_WIDTH" ]; then
        upto="$PROGRESS_WIDTH"
    fi
    local seg="" c
    while [ "$cur_col" -lt "$upto" ]; do
        c=$(( cur_col + 1 ))
        if [ "$c" -eq "$letter_pos" ] && [ -n "$line_ch" ]; then
            seg="${seg}${line_ch}"
        elif [ "$c" -le "$target_filled" ]; then
            seg="${seg}:"
        else
            seg="${seg}."
        fi
        cur_col="$c"
    done
    if [ -n "$seg" ]; then
        printf '%s' "$seg"
    fi
    return 0
}

_progress_close_line() {
    local th="$1" hc="$2" ht="$3"
    _progress_advance_cols "$PROGRESS_WIDTH"
    printf '| %3d%% %4s/%s\n' "$th" "$hc" "$ht"
    line_open=0
    line_idx=$(( line_idx + 1 ))
}

check_captive_portal() {
    command -v curl >/dev/null 2>&1 || return 0

    local portal_url="${HACPASAPORT_PORTAL_CHECK_URL:-http://connectivitycheck.gstatic.com/generate_204}"
    local probe_out=""
    local probe_rc=0
    probe_out="$(curl -sS --connect-timeout 3 --max-time 5 -o /dev/null -w '%{http_code}|%{size_download}' "$portal_url" 2>/dev/null)" || probe_rc=$?

    if [ "$probe_rc" -ne 0 ]; then
        return 0
    fi

    local code="${probe_out%%|*}"
    local size="${probe_out#*|}"
    case "$code" in
        301|302|303|307|308|407|511)
            warn "Ağ kimlik doğrulaması (FortiGate / Captive Portal) algılandı! (HTTP $code)"
            warn "İndirme başarısız olursa önce tarayıcınızdan ağ/internet oturumunu açıp kurulumu tekrar çalıştırın."
            ;;
        200)
            if [ "${size:-0}" -gt 0 ] 2>/dev/null; then
                warn "Ağ kimlik doğrulaması (FortiGate / Captive Portal) algılandı!"
                warn "İndirme başarısız olursa önce tarayıcınızdan ağ/internet oturumunu açıp kurulumu tekrar çalıştırın."
            fi
            ;;
    esac
}

download_from_url() {
    local raw_url="$1"
    local target_zip="$2"
    local url
    url="$(normalize_url "$raw_url")"

    if is_placeholder_url "$url"; then
        warn "Bu kaynak için henüz geçerli bir bağlantı tanımlanmamış, atlanıyor."
        return 1
    fi

    local total=0
    total="$(get_remote_size "$url")"
    [ -z "$total" ] && total=0

    local part_file="${target_zip}.part.$$"
    rm -f "$part_file"
    ACTIVE_PART_FILE="$part_file"

    curl -fsSL --connect-timeout 15 --max-time 900 --retry 2 --retry-delay 2 "$url" -o "$part_file" >/dev/null 2>&1 &
    local dpid=$!
    ACTIVE_CURL_PID="$dpid"

    local line_idx=1
    local line_open=0
    local cur_col=0
    local letter_pos=1
    local target_filled=0
    local line_ch=""
    local last_report
    last_report="$(date +%s)"

    while kill -0 "$dpid" 2>/dev/null; do
        sleep 0.25
        local cur=0
        cur="$(stat -c %s "$part_file" 2>/dev/null || echo 0)"
        local hc
        hc="$(format_bytes "$cur")"

        if [ "$total" -gt 0 ]; then
            local pct=$(( cur * 100 / total ))
            [ "$pct" -gt 100 ] && pct=100
            local ht
            ht="$(format_bytes "$total")"
            while [ "$line_idx" -le "${#PROGRESS_TH[@]}" ]; do
                if [ "$line_open" -eq 0 ]; then
                    _progress_open_line
                fi
                local th="${PROGRESS_TH[$((line_idx-1))]}"
                local desired=$(( pct * PROGRESS_WIDTH / 100 ))
                [ "$desired" -gt "$target_filled" ] && desired="$target_filled"
                _progress_advance_cols "$desired"
                if [ "$pct" -ge "$th" ]; then
                    _progress_close_line "$th" "$hc" "$ht"
                else
                    break
                fi
            done
        else
            local now
            now="$(date +%s)"
            if [ $(( now - last_report )) -ge 3 ]; then
                printf 'İndiriliyor: %s indirildi...\n' "$hc"
                last_report="$now"
            fi
        fi
    done

    local rc=0
    wait "$dpid" || rc=$?
    ACTIVE_CURL_PID=""

    if [ "$rc" -eq 0 ] && verify_zip_file "$part_file"; then
        mv -f "$part_file" "$target_zip"
        ACTIVE_PART_FILE=""
        if [ "$EUID" -eq 0 ]; then
            chown "$TARGET_USER:$TARGET_GROUP" "$target_zip"
        fi

        if [ "$total" -gt 0 ]; then
            local hf
            hf="$(format_bytes "$total")"
            while [ "$line_idx" -le "${#PROGRESS_TH[@]}" ]; do
                if [ "$line_open" -eq 0 ]; then
                    _progress_open_line
                fi
                _progress_close_line "${PROGRESS_TH[$((line_idx-1))]}" "$hf" "$hf"
            done
        else
            printf 'İndirme Tamamlandı: Dosya başarıyla alındı.\n'
        fi
        return 0
    else
        if [ "$line_open" -eq 1 ]; then
            printf '\n'
        fi
        if [ "$rc" -eq 35 ] || [ "$rc" -eq 51 ] || [ "$rc" -eq 60 ]; then
            warn "SSL/Sertifika hatası (curl kodu: $rc). Ağda FortiGate/Proxy kimlik doğrulaması veya SSL denetimi olabilir."
        elif [ "$rc" -eq 6 ] || [ "$rc" -eq 7 ] || [ "$rc" -eq 28 ]; then
            warn "Sunucuya erişilemedi (curl kodu: $rc). İnternet bağlantısını veya güvenlik duvarını kontrol edin."
        elif [ "$rc" -eq 0 ] && [ -s "$part_file" ]; then
            if head -c 2048 "$part_file" 2>/dev/null | grep -qiE '<html|<!doctype|fgtauth|forti|captive|authentication|login'; then
                warn "ZIP yerine HTML/ağ kimlik doğrulama sayfası alındı (FortiGate portalı veya erişim onayı olabilir). Tarayıcıdan ağ oturumunu açıp tekrar deneyin."
            fi
        fi
        rm -f "$part_file"
        ACTIVE_PART_FILE=""
        return 1
    fi
}

download_package() {
    if [ "$FORCE" -eq 0 ] && [ -s "$ZIP_FILE" ] && verify_zip_file "$ZIP_FILE"; then
        log "Geçerli kurulum önbelleği bulundu, indirme atlanıyor: $ZIP_FILE"
        return 0
    fi

    check_captive_portal

    if [ -n "$CUSTOM_URL" ]; then
        log "Özel URL üzerinden indiriliyor..."
        if download_from_url "$CUSTOM_URL" "$ZIP_FILE"; then
            return 0
        fi
        err "Belirtilen URL'den indirme başarısız oldu: $CUSTOM_URL"
        exit 1
    fi

    local gdrive_url="https://drive.usercontent.google.com/download?id=${GDRIVE_FILE_ID}&export=download&confirm=t"
    local -a sources=()
    case "$SOURCE_FILTER" in
        diyanet) sources=("Diyanet Bulut|$DIYANET_URL") ;;
        github)  sources=("GitHub Releases|$GITHUB_URL") ;;
        gdrive)  sources=("Google Drive|$gdrive_url") ;;
        *)
            sources=(
                "Diyanet Bulut|$DIYANET_URL"
                "GitHub Releases|$GITHUB_URL"
                "Google Drive|$gdrive_url"
            )
            ;;
    esac

    local entry name url
    for entry in "${sources[@]}"; do
        name="${entry%%|*}"
        url="${entry#*|}"
        log "Kurulum paketi indiriliyor ($name)..."
        if download_from_url "$url" "$ZIP_FILE"; then
            return 0
        fi
        warn "$name üzerinden indirme başarısız oldu."
    done

    err "Hiçbir indirme kaynağından paket alınamadı."
    err "Paylaşım adreslerini kontrol edin veya yerel test için --local-zip <dosya.zip> kullanın."
    exit 1
}

# --- KURULUM AKIŞI ---
log "HacPasaport Kurulum Süreci Başlıyor (Hedef kullanıcı: $TARGET_USER)..."

check_hardware
check_legacy_opt_install
ensure_system_packages

INSTALL_ZIP=""
if [ -n "$LOCAL_ZIP" ]; then
    log "Yerel ZIP dosyası doğrulanıyor: $LOCAL_ZIP"
    if ! verify_zip_file "$LOCAL_ZIP"; then
        exit 1
    fi
    if [ "$EUID" -eq 0 ] && ! run_as_target test -r "$LOCAL_ZIP" 2>/dev/null; then
        TMP_LOCAL_COPY="$(mktemp "$TARGET_HOME/.hacpasaport-local-XXXXXX.zip")"
        cp -f "$LOCAL_ZIP" "$TMP_LOCAL_COPY"
        chown "$TARGET_USER:$TARGET_GROUP" "$TMP_LOCAL_COPY"
        chmod 0644 "$TMP_LOCAL_COPY"
        INSTALL_ZIP="$TMP_LOCAL_COPY"
    else
        INSTALL_ZIP="$LOCAL_ZIP"
    fi
else
    download_package
    INSTALL_ZIP="$ZIP_FILE"
fi

# --- ÇIKARMA VE YERLEŞTİRME ---
log "Dosyalar çıkarılıyor ($APP_DIR)..."
STAGE_DIR="$(run_as_target mktemp -d "$TARGET_HOME/.hacpasaport-stage-XXXXXX")"
run_as_target unzip -q -o "$INSTALL_ZIP" -d "$STAGE_DIR"

EXTRACTED_ROOT="$STAGE_DIR"
if [ ! -f "$STAGE_DIR/pasaport.sh" ]; then
    shopt -s nullglob dotglob
    top_entries=("$STAGE_DIR"/*)
    shopt -u nullglob dotglob
    if [ "${#top_entries[@]}" -eq 1 ] && [ -d "${top_entries[0]}" ] && [ -f "${top_entries[0]}/pasaport.sh" ]; then
        EXTRACTED_ROOT="${top_entries[0]}"
    fi
fi

if [ ! -f "$EXTRACTED_ROOT/pasaport.sh" ] || [ ! -f "$EXTRACTED_ROOT/swingUI.jar" ]; then
    err "ZIP arşivi beklenen HacPasaport dosyalarını içermiyor (pasaport.sh / swingUI.jar eksik)."
    exit 1
fi

if [ -e "$APP_DIR" ]; then
    log "Mevcut kurulum güncelleniyor: $APP_DIR"
    rm -rf "$APP_DIR"
fi

run_as_target mv "$EXTRACTED_ROOT" "$APP_DIR"
rm -rf "$STAGE_DIR"
STAGE_DIR=""

# --- ÇALIŞTIRMA İZİNLERİ VE YEDEK HAZIRLIKLAR ---
for exe in "$APP_DIR/pasaport.sh" "$APP_DIR/sc.sh" "$APP_DIR/patch_opencv.py" "$APP_DIR/patch_swingui.py" "$APP_DIR/sertifika.py"; do
    [ -f "$exe" ] && chmod +x "$exe"
done
if [ -d "$APP_DIR/jre241/bin" ]; then
    chmod +x "$APP_DIR/jre241/bin/"*
fi

if [ ! -f "$APP_DIR/opencv-3.4.2-0.jar" ] && [ -f "$APP_DIR/opencv-3.4.2-0.jar.tar.gz" ]; then
    log "OpenCV paketi açılıyor ve yamalanıyor..."
    run_as_target tar -xzf "$APP_DIR/opencv-3.4.2-0.jar.tar.gz" -C "$APP_DIR"
    if [ -f "$APP_DIR/patch_opencv.py" ] && command -v python3 >/dev/null 2>&1; then
        run_as_target python3 "$APP_DIR/patch_opencv.py" "$APP_DIR/opencv-3.4.2-0.jar"
    fi
    rm -f "$APP_DIR/opencv-3.4.2-0.jar.tar.gz"
fi

if [ ! -f "$APP_DIR/cacerts" ] && [ -f "$APP_DIR/sertifika.py" ] && command -v python3 >/dev/null 2>&1; then
    log "GlobalSign SSL truststore oluşturuluyor..."
    run_as_target python3 "$APP_DIR/sertifika.py" "$APP_DIR/jre241" || warn "Sertifika truststore oluşturulamadı."
fi

# --- MASAÜSTÜ VE MENÜ KISAYOLLARI ---
log "Uygulama ve masaüstü kısayolları oluşturuluyor..."
APPS_DIR="$TARGET_HOME/.local/share/applications"
ICON_PATH="$APP_DIR/icon/canon-lide-210.png"
[ ! -f "$ICON_PATH" ] && ICON_PATH="scanner"

run_as_target mkdir -p "$APPS_DIR"
DESKTOP_CONTENT="[Desktop Entry]
Version=1.0
Type=Application
Name=Pasaport Tarayıcı
Comment=Diyanet Pasaport Tarayıcı Uygulaması
Exec=$APP_DIR/pasaport.sh
Icon=$ICON_PATH
Categories=Utility;Office;
Terminal=false
StartupNotify=true"

APP_DESKTOP_FILE="$APPS_DIR/$DESKTOP_FILE_NAME"
run_as_target bash -c 'printf "%s\n" "$1" > "$2"' _ "$DESKTOP_CONTENT" "$APP_DESKTOP_FILE"
chmod +x "$APP_DESKTOP_FILE"

for DESKTOP_DIR in "$TARGET_HOME/Masaüstü" "$TARGET_HOME/Desktop"; do
    if [ -d "$DESKTOP_DIR" ]; then
        run_as_target cp "$APP_DESKTOP_FILE" "$DESKTOP_DIR/$DESKTOP_FILE_NAME"
        chmod +x "$DESKTOP_DIR/$DESKTOP_FILE_NAME"
        if command -v gio >/dev/null 2>&1; then
            run_as_target env DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${TARGET_UID}/bus" \
                gio set "$DESKTOP_DIR/$DESKTOP_FILE_NAME" 'metadata::trusted' yes 2>/dev/null || true
        fi
    fi
done

fix_ownership

log "Kurulum başarıyla tamamlandı!"
log "Kurulum dizini : $APP_DIR"
log "Başlatma komutu : $APP_DIR/pasaport.sh"
if [ "$LEGACY_OPT_FOUND" -eq 1 ]; then
    echo ""
    warn "Hatırlatma: Eski /opt kurulumunu kaldırmayı unutmayın:"
    if [ -e "$LEGACY_OPT_DIR" ]; then
        warn "  sudo rm -rf $LEGACY_OPT_DIR"
    fi
    if [ "${#LEGACY_DESKTOP_FILES[@]}" -gt 0 ]; then
        warn "  sudo rm -f ${LEGACY_DESKTOP_FILES[*]}"
    fi
fi
