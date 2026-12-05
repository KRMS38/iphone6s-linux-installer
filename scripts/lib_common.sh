#!/usr/bin/env bash
# ==============================================================================
# iphone6s-linux-installer — Ortak Yardımcı Kütüphane (scripts/lib_common.sh)
# ==============================================================================
# Live CD disk koruması, ext4 sanal konteyner yönetimi, DFU algılama,
# board/SoC tespiti, SSH bağlantı yardımcıları ve renkli rehber çıktıları.
# ==============================================================================

# --- Renkler ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
MAGENTA='\033[0;35m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

info()   { echo -e "${CYAN}[BİLGİ]${NC} $*"; }
ok()     { echo -e "${GREEN}[TAMAM]${NC} $*"; }
warn()   { echo -e "${YELLOW}[UYARI]${NC} $*"; }
err()    { echo -e "${RED}[HATA]${NC} $*" >&2; }

header() {
    echo ""
    echo -e "${BOLD}${BLUE}================================================================${NC}"
    echo -e "${BOLD}${BLUE}  $*${NC}"
    echo -e "${BOLD}${BLUE}================================================================${NC}"
}

step_box() {
    local title="$1"
    shift
    echo ""
    echo -e "${BOLD}${MAGENTA}┌──────────────────────────────────────────────────────────────┐${NC}"
    echo -e "${BOLD}${MAGENTA}│  ${title}${NC}"
    echo -e "${BOLD}${MAGENTA}└──────────────────────────────────────────────────────────────┘${NC}"
    for line in "$@"; do
        echo -e "  ${line}"
    done
    echo ""
}

# --- Root kontrolü (pmbootstrap root olarak çalıştırılmamalı) ---
require_non_root() {
    if [ "$(id -u)" -eq 0 ]; then
        err "Bu scripti doğrudan 'sudo' ile çalıştırmayın!"
        err "Normal kullanıcı ile çalıştırın; gerektiğinde kendisi sudo şifresi ister."
        echo "  Doğru kullanım: bash \"$0\""
        exit 1
    fi
}

# --- Çalışma Alanını Başlat (Live CD Koruması + NTFS/exFAT ext4 Konteyner) ---
# Beklenen değişkenler: REPO_DIR
# Tanımladığı değişkenler:
#   MNT_DIR, IMG_FILE, WORK_ROOT, USING_LOOP_IMG, USING_BIND_MNT,
#   PMB_CFG, PMB_WORK, PMB_BIN, REMOTE_BOOT_DIR, ORCHARD_DIR, ORCHARD_BIN,
#   ORCHARD_SRC, ORCHARD_KDIR, ORCHARD_CACHE, ORCHARD_FW_OUT,
#   OUT_NETBOOT_MACHO, OUT_NVME_INITFS, OUT_NVME_MACHO, OUT_STUB, STATE_FILE
init_workspace() {
    local mode="${1:-full}"   # full | attach
    MNT_DIR="/mnt/iphone6s_linux"
    IMG_FILE="${REPO_DIR}/pmos_ext4.img"
    USING_LOOP_IMG=0
    USING_BIND_MNT=0
    EXT4_IMG_SIZE_GB="${EXT4_IMG_SIZE_GB:-30}"

    # Eski kurulumdan /mnt/pmos_iphone6s bağlıysa uyumluluk için destekle
    if [ "$mode" = "attach" ] && ! mountpoint -q "$MNT_DIR" 2>/dev/null && mountpoint -q "/mnt/pmos_iphone6s" 2>/dev/null; then
        MNT_DIR="/mnt/pmos_iphone6s"
    fi

    local fs_type mount_opts avail_kb avail_gb root_avail_mb
    fs_type="$(df -T "$REPO_DIR" | awk 'NR==2 {print $2}')"
    mount_opts="$(findmnt -no OPTIONS -T "$REPO_DIR" 2>/dev/null || true)"
    avail_kb="$(df -Pk "$REPO_DIR" | awk 'NR==2 {print $4}')"
    avail_gb=$(( avail_kb / 1024 / 1024 ))
    root_avail_mb="$(df -Pm / | awk 'NR==2 {print $4}')"

    if [ "$mode" = "attach" ]; then
        if mountpoint -q "$MNT_DIR" 2>/dev/null; then
            WORK_ROOT="$MNT_DIR"
            USING_LOOP_IMG=1
        elif [ -f "$IMG_FILE" ]; then
            info "Çalışma konteyneri bağlanıyor: $IMG_FILE -> $MNT_DIR"
            sudo mkdir -p "$MNT_DIR"
            sudo mount -o loop,exec,dev,suid "$IMG_FILE" "$MNT_DIR"
            sudo chown "$(id -u):$(id -g)" "$MNT_DIR"
            WORK_ROOT="$MNT_DIR"
            USING_LOOP_IMG=1
        elif [ -d "${REPO_DIR}/pmos_work" ]; then
            local raw_work="${REPO_DIR}/pmos_work"
            if [[ "$raw_work" == *" "* ]]; then
                USING_BIND_MNT=1
                sudo mkdir -p "$MNT_DIR"
                sudo mount --bind "$raw_work" "$MNT_DIR"
                WORK_ROOT="$MNT_DIR"
            else
                WORK_ROOT="$raw_work"
            fi
        else
            err "Henüz kurulum yapılmamış! Önce 'bash install.sh' çalıştırın."
            exit 1
        fi
    else
        info "Klasör yolu   : $REPO_DIR"
        info "Dosya sistemi : $fs_type (Boş alan: ~${avail_gb} GB)"
        info "Sistem '/'    : Boş alan ~${root_avail_mb} MB"

        # Live CD RAM diski uyarısı
        case "$fs_type" in
            overlay|tmpfs|squashfs|aufs)
                echo ""
                warn "DİKKAT! Bu klasör Live CD'nin RAM diski ($fs_type) üzerinde duruyor!"
                warn "Live CD RAM'i kurulum sırasında dolup bilgisayar donabilir."
                warn "Bu klasörü harici bir USB diske veya bilgisayarın sabit diskindeki"
                warn "(NTFS / exFAT / ext4) bir klasöre taşıyıp oradan çalıştırmanız önerilir."
                echo ""
                read -r -p "Yine de burada devam etmek istiyor musunuz? (e/H): " ans
                [[ "$ans" =~ ^[eEyY]$ ]] || exit 1
                ;;
        esac

        if [[ "$fs_type" == "vfat" || "$fs_type" == "msdos" ]]; then
            err "Bu klasör FAT32 ($fs_type) dosya sisteminde!"
            err "FAT32 4 GB dosya sınırına sahip olduğu için kurulum yapılamaz."
            err "Lütfen klasörü ext4, NTFS veya exFAT bir diske kopyalayıp tekrar çalıştırın."
            exit 1
        fi

        local needs_loop=0
        case "$fs_type" in
            ext2|ext3|ext4|btrfs|xfs|f2fs|zfs|overlay|tmpfs)
                if [[ "$mount_opts" == *noexec* || "$mount_opts" == *nodev* ]]; then
                    needs_loop=1
                fi
                ;;
            *)
                needs_loop=1
                ;;
        esac

        if [ "$needs_loop" -eq 1 ]; then
            USING_LOOP_IMG=1
            info "Dosya sistemi ($fs_type) Linux chroot izinlerini doğrudan desteklemiyor."
            info "Klasör içinde sparse ext4 konteyner kullanılacak: $IMG_FILE"
            info "(Live CD '/' diskinden yer harcamaz, sadece kullanılan kadar alan kaplar.)"

            if ! mountpoint -q "$MNT_DIR" 2>/dev/null; then
                if [ ! -f "$IMG_FILE" ]; then
                    if [ "$avail_gb" -lt 10 ]; then
                        warn "Diskte ~${avail_gb} GB boş alan görünüyor (Plasma Desktop için 12+ GB önerilir)."
                        read -r -p "Yine de devam edilsin mi? (e/H): " ans
                        [[ "$ans" =~ ^[eEyY]$ ]] || exit 1
                    fi

                    info "${EXT4_IMG_SIZE_GB} GB sparse ext4 konteyner oluşturuluyor..."
                    if ! truncate -s "${EXT4_IMG_SIZE_GB}G" "$IMG_FILE" 2>/dev/null; then
                        dd if=/dev/zero of="$IMG_FILE" bs=1M count=0 seek=$(( EXT4_IMG_SIZE_GB * 1024 )) status=none
                    fi
                    if ! command -v mkfs.ext4 >/dev/null 2>&1; then
                        err "mkfs.ext4 bulunamadı! Lütfen 'sudo apt install e2fsprogs' kurun."
                        exit 1
                    fi
                    mkfs.ext4 -q -F -L "pmos_work" "$IMG_FILE"
                    ok "ext4 konteyner hazır."
                else
                    # Mevcut konteyner 20 GB'den küçükse büyütmeyi teklif et (Plasma için önemli)
                    local cur_bytes cur_gb
                    cur_bytes="$(stat -c '%s' "$IMG_FILE" 2>/dev/null || echo 0)"
                    cur_gb=$(( cur_bytes / 1024 / 1024 / 1024 ))
                    if [ "$cur_gb" -gt 0 ] && [ "$cur_gb" -lt 22 ]; then
                        warn "Mevcut pmos_ext4.img boyutu ${cur_gb} GB (Plasma Desktop için 30 GB önerilir)."
                        read -r -p "Konteyneri 30 GB'ye büyütelim mi? (E/h): " grow_ans
                        if [[ ! "$grow_ans" =~ ^[hHnN]$ ]]; then
                            truncate -s 30G "$IMG_FILE"
                            e2fsck -f -p "$IMG_FILE" || true
                            resize2fs "$IMG_FILE"
                            ok "pmos_ext4.img 30 GB'ye genişletildi."
                        fi
                    fi
                fi

                info "Konteyner $MNT_DIR noktasına bağlanıyor (sudo gerekli)..."
                sudo mkdir -p "$MNT_DIR"
                sudo mount -o loop,exec,dev,suid "$IMG_FILE" "$MNT_DIR"
                sudo chown "$(id -u):$(id -g)" "$MNT_DIR"
            fi
            WORK_ROOT="$MNT_DIR"
        else
            local raw_work="${REPO_DIR}/pmos_work"
            mkdir -p "$raw_work"
            if [[ "$raw_work" == *" "* ]]; then
                USING_BIND_MNT=1
                warn "Klasör yolunda boşluk var; derleme araçları için $MNT_DIR üzerine bind-mount yapılıyor."
                if ! mountpoint -q "$MNT_DIR" 2>/dev/null; then
                    sudo mkdir -p "$MNT_DIR"
                    sudo mount --bind "$raw_work" "$MNT_DIR"
                fi
                WORK_ROOT="$MNT_DIR"
            else
                WORK_ROOT="$raw_work"
            fi
        fi
    fi

    mkdir -p \
        "$WORK_ROOT/bin" \
        "$WORK_ROOT/tmp" \
        "$WORK_ROOT/logs" \
        "$WORK_ROOT/config" \
        "$WORK_ROOT/cache/pip" \
        "$WORK_ROOT/data" \
        "$WORK_ROOT/apt/archives/partial" \
        "$WORK_ROOT/apt/lists/partial" \
        "$WORK_ROOT/apt/lists/auxfiles" \
        "$WORK_ROOT/pmbootstrap_work" \
        "$WORK_ROOT/orchard/cache" \
        "$WORK_ROOT/orchard/firmware_out" \
        "$WORK_ROOT/output"

    export TMPDIR="$WORK_ROOT/tmp"
    export TEMP="$WORK_ROOT/tmp"
    export TMP="$WORK_ROOT/tmp"
    export XDG_CONFIG_HOME="$WORK_ROOT/config"
    export XDG_CACHE_HOME="$WORK_ROOT/cache"
    export XDG_DATA_HOME="$WORK_ROOT/data"
    export PIP_CACHE_DIR="$WORK_ROOT/cache/pip"
    export PATH="$WORK_ROOT/bin:$PATH"

    PMB_CFG="$WORK_ROOT/config/pmbootstrap_v3.cfg"
    PMB_WORK="$WORK_ROOT/pmbootstrap_work"
    PMB_BIN="$WORK_ROOT/bin/pmbootstrap"
    REMOTE_BOOT_DIR="$WORK_ROOT/remote_boot"

    ORCHARD_VER="${ORCHARD_VER:-v0.3.24}"
    TOOLS_VER="${TOOLS_VER:-v0.3.20}"
    ORCHARD_DIR="$WORK_ROOT/orchard"
    ORCHARD_BIN="$WORK_ROOT/bin/orchard"
    ORCHARD_SRC="$ORCHARD_DIR/src"
    ORCHARD_KDIR="$ORCHARD_DIR/apple-16k"
    ORCHARD_CACHE="$ORCHARD_DIR/cache"
    ORCHARD_FW_OUT="$ORCHARD_DIR/firmware_out"

    OUT_NETBOOT_MACHO="$WORK_ROOT/output/m1n1-linux.macho"
    OUT_NVME_INITFS="$WORK_ROOT/output/initramfs-nvme.cpio.gz"
    OUT_NVME_MACHO="$WORK_ROOT/output/m1n1-pmos-nvme.macho"
    OUT_STUB="$WORK_ROOT/output/idevice-monitor-stub.macho"
    STATE_FILE="$WORK_ROOT/config/installer_state.env"

    # Kaydedilmiş durum varsa yükle (model, board, kullanıcı adı vb.)
    if [ -f "$STATE_FILE" ]; then
        # shellcheck disable=SC1090
        source "$STATE_FILE"
    fi

    IPHONE_VARIANT="${PMOS_IPHONE_VARIANT:-${IPHONE_VARIANT:-6s}}"
    PMOS_IP="${PMOS_IP:-172.16.42.1}"
}

save_state() {
    cat > "$STATE_FILE" <<EOF
IPHONE_VARIANT="${IPHONE_VARIANT:-6s}"
BOARD_NAME="${BOARD_NAME:-}"
PMOS_USER="${PMOS_USER:-}"
PMOS_UI="${PMOS_UI:-plasma-desktop}"
INSTALL_MODE="${INSTALL_MODE:-wipe}"
EOF
}

# --- DFU Moduna Giriş Rehberi ve Otomatik Algılama ---
wait_for_dfu() {
    local purpose="${1:-iPhone 6s DFU Modu Gerekli}"
    step_box "$purpose" \
        "${YELLOW}${BOLD}iPhone 6s / 6s Plus'ı DFU Moduna Nasıl Alırsınız?${NC}" \
        "1. ${BOLD}USB-A → Lightning${NC} kablosu ile bilgisayara bağlayın ${RED}(USB-C → Lightning kablo KULLANMAYIN!)${NC}" \
        "2. Telefon açıksa bile direkt şu tuşlara aynı anda basın: ${BOLD}GÜÇ (Power) + HOME${NC}" \
        "3. Tam ${BOLD}8 saniye${NC} boyunca ikisini birden basılı tutun (ekran kararır)." \
        "4. 8. saniyede ${BOLD}GÜÇ tuşunu bırakın${NC}, ama ${BOLD}HOME tuşunu 10 saniye daha${NC} basılı tutmaya devam edin." \
        "5. ${GREEN}Ekran TAMAMEN SİYAH kalmalıdır!${NC} (Apple logosu veya kablo simgesi çıkarsa 2. adımdan tekrar deneyin.)"

    if lsusb | grep -qi "05ac:1227"; then
        ok "iPhone DFU modunda algılandı! (USB ID: 05ac:1227)"
    else
        info "DFU modu bekleniyor (USB ID 05ac:1227)... İptal için Ctrl+C"
        while ! lsusb | grep -qi "05ac:1227"; do
            sleep 1
        done
        sleep 1
        ok "iPhone DFU modunda algılandı! (USB ID: 05ac:1227)"
    fi

    # SoC / CPID bilgisini oku ve board adını otomatik belirle
    local cpid
    cpid="$(sudo irecovery -q 2>/dev/null | awk -F': ' '/^CPID:/ {print tolower($2)}' | tr -d '\r\n ' || true)"
    case "$cpid" in
        0x8000)
            if [ "${IPHONE_VARIANT:-6s}" = "6splus" ]; then
                BOARD_NAME="n66"
                info "Algılanan SoC: Apple A9 Samsung (S8000) → Board: n66 (iPhone 6s Plus)"
            else
                BOARD_NAME="n71"
                info "Algılanan SoC: Apple A9 Samsung (S8000) → Board: n71 (iPhone 6s)"
            fi
            save_state
            ;;
        0x8003)
            if [ "${IPHONE_VARIANT:-6s}" = "6splus" ]; then
                BOARD_NAME="n66m"
                info "Algılanan SoC: Apple A9 TSMC (S8003) → Board: n66m (iPhone 6s Plus)"
            else
                BOARD_NAME="n71m"
                info "Algılanan SoC: Apple A9 TSMC (S8003) → Board: n71m (iPhone 6s)"
            fi
            save_state
            ;;
        *)
            [ -n "$cpid" ] && info "Algılanan CPID: $cpid"
            ;;
    esac
}

# --- Kart (Board) Tespiti (DFU önbelleği veya kayıtlı durumdan) ---
detect_board() {
    if [ -n "${BOARD:-}" ]; then
        echo "$BOARD"
        return
    fi
    if [ -n "${BOARD_NAME:-}" ]; then
        echo "$BOARD_NAME"
        return
    fi
    local cache_dir="${REMOTE_BOOT_DIR}/cache"
    if ls "${cache_dir}"/*n71map* >/dev/null 2>&1; then
        echo "n71m"
    elif ls "${cache_dir}"/*n71ap* >/dev/null 2>&1; then
        echo "n71"
    elif ls "${cache_dir}"/*n66map* >/dev/null 2>&1; then
        echo "n66m"
    elif ls "${cache_dir}"/*n66ap* >/dev/null 2>&1; then
        echo "n66"
    elif [ "${IPHONE_VARIANT:-6s}" = "6splus" ]; then
        echo "n66m"
    else
        echo "n71m"
    fi
}

# --- SSH kullanıcı adını bul ---
detect_pmos_user() {
    if [ -n "${PMOS_USER:-}" ]; then
        echo "$PMOS_USER"
        return
    fi
    local u=""
    if [ -x "${PMB_BIN:-}" ]; then
        u="$("$PMB_BIN" config user 2>/dev/null || true)"
    fi
    echo "${u:-iphone}"
}

# --- Güvenli Unmount ---
unmount_workspace() {
    header "Chroot Kapatma ve Çalışma Diskini Ayırma"
    if [ -x "${PMB_BIN:-}" ]; then
        info "pmbootstrap chroot'ları kapatılıyor..."
        "$PMB_BIN" shutdown || true
    fi
    if mountpoint -q "$MNT_DIR" 2>/dev/null; then
        info "$MNT_DIR bağlantısı kesiliyor..."
        sudo umount "$MNT_DIR"
        ok "$MNT_DIR güvenle ayrıldı."
    else
        info "$MNT_DIR zaten bağlı değil."
    fi
}

# --- Durum Özeti ---
show_workspace_status() {
    header "Çalışma Alanı ve Disk Durumu"
    echo -e "  ${BOLD}Klasör         :${NC} $REPO_DIR"
    echo -e "  ${BOLD}Çalışma Alanı  :${NC} $WORK_ROOT"
    echo -e "  ${BOLD}Model / Board  :${NC} iPhone ${IPHONE_VARIANT} (${BOARD_NAME:-otomatik})"
    echo -e "  ${BOLD}NVMe Boot İmaj :${NC} $( [ -f "$OUT_NVME_MACHO" ] && echo "HAZIR ($(du -h "$OUT_NVME_MACHO" | awk '{print $1}'))" || echo "Henüz oluşturulmadı" )"
    echo ""
    df -h / "$REPO_DIR" "$WORK_ROOT" | uniq
    echo ""
    du -sh "$WORK_ROOT"/* 2>/dev/null || true
}
