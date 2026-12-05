#!/usr/bin/env bash
# ==============================================================================
# iPhone 6s / 6s Plus (Apple A9) — Otomatik Tam Native Linux Kurulum Aracı
# ==============================================================================
# Bu araç tek komutla:
#   1. Gerekli tüm araçları (pmbootstrap, ipsw, remote_boot, Orchard kernel/CLI)
#      bu klasörün içine kurar (Linux Mint / Ubuntu Live CD RAM diskini doldurmaz).
#   2. iPhone 6s / 6s Plus (S8000 Samsung / S8003 TSMC) çipini otomatik algılar.
#   3. postmarketOS + Orchard 7.3.0-rc1-orchard-apple-16k çekirdeği + tüm Apple
#      firmware'lerini (dokunmatik, Wi-Fi, Bluetooth, ses, pil, NVMe) hazırlar.
#   4. Geçici Netboot ile telefonu açıp dahili NVMe SSD (/dev/nvme0n1) üzerindeki
#      iOS'u silerek (veya Dual-Boot modunda koruyarak) kalıcı Linux kurar.
#   5. Kablosuz kullanım için NVMe boot imajını (m1n1-pmos-nvme.macho) paketler
#      ve telefonu doğrudan dahili NVMe'den başlatır.
#
# Kullanım:
#   bash install.sh             # Tam otomatik kurulum sihirbazı (varsayılan)
#   bash install.sh --dualboot  # iOS'u silmeden Dual-Boot kurulumu
#   bash install.sh --boot      # Kurulu Linux'u dahili NVMe'den başlat (boot.sh)
#   bash install.sh --menu      # Gelişmiş / adım adım menü
#   bash install.sh --status    # Disk ve çalışma alanı durumu
#   bash install.sh --unmount   # Chroot'ları kapat ve çalışma diskini ayır
# ==============================================================================

set -Eeuo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib_common.sh
source "${REPO_DIR}/scripts/lib_common.sh"

require_non_root

NETBOOT_PID=""
SSH_CTL="/tmp/iphone6s_ssh_${USER}_$$.sock"

cleanup_runtime() {
    set +e
    if [ -S "$SSH_CTL" ]; then
        ssh -S "$SSH_CTL" -O exit "${PMOS_USER:-iphone}@${PMOS_IP:-172.16.42.1}" 2>/dev/null || true
        rm -f "$SSH_CTL"
    fi
    if [ -n "${NETBOOT_PID:-}" ] && kill -0 "$NETBOOT_PID" 2>/dev/null; then
        info "Arka plandaki geçici Netboot sunucusu durduruluyor..."
        kill "$NETBOOT_PID" 2>/dev/null || true
        sudo pkill -f "nbd-server" 2>/dev/null || true
        wait "$NETBOOT_PID" 2>/dev/null || true
        NETBOOT_PID=""
    fi
}
trap cleanup_runtime EXIT INT TERM

# --- Kullanım Yardımı ---
show_help() {
    cat <<'EOF'
iPhone 6s / 6s Plus — Otomatik Native Linux Kurulum Aracı

Kullanım:
  bash install.sh             Tam otomatik kurulum sihirbazı (iOS sil / Dual-Boot seçilebilir)
  bash install.sh --dualboot  iOS'u koruyarak Dual-Boot kurulumu başlat
  bash install.sh --boot      Kurulu Linux'u dahili NVMe'den başlat (bash boot.sh ile aynı)
  bash install.sh --menu      Gelişmiş / adım adım menü
  bash install.sh --status    Çalışma alanı ve disk durumunu göster
  bash install.sh --unmount   Chroot'ları kapat ve ext4 konteyneri ayır
  bash install.sh --help      Bu yardım mesajını göster
EOF
}

# --- Sihirbaz Girişi (Kullanıcı Tercihleri + Yol Haritası) ---
wizard_intro() {
    local forced_mode="${1:-}"
    clear 2>/dev/null || true
    echo -e "${BOLD}${CYAN}"
    cat <<'BANNER'
  _ ____  _                      __        _     _
 (_)  _ \| |__   ___  _ __   ___/ /_  ___ | |   (_)_ __  _   ___  __
 | | |_) | '_ \ / _ \| '_ \ / _ \ '_ \/ __| |   | | '_ \| | | \ \/ /
 | |  __/| | | | (_) | | | |  __/ (_) \__ \ |___| | | | | |_| |>  <
 |_|_|   |_| |_|\___/|_| |_|\___|\___/|___/_____|_|_| |_|\__,_/_/\_\
BANNER
    echo -e "${NC}"
    echo -e "${BOLD}  iPhone 6s / 6s Plus (Apple A9) — Tam Native Linux Otomatik Kurulum Aracı${NC}"
    echo -e "${DIM}  postmarketOS + Orchard 7.3.0-rc1-apple-16k Kernel + Apple Firmware + NVMe${NC}"
    echo "========================================================================"
    echo ""
    echo -e "${BOLD}Bu script kurulum boyunca size 5 adımda rehberlik edecektir:${NC}"
    echo "  1. Gerekli araçları ve Orchard sürücülerini bu klasöre indirip kurar"
    echo "  2. iPhone'u DFU moduna alıp çipi (S8000/S8003) algılar ve ön hazırlığı yapar"
    echo "  3. Seçtiğiniz masaüstü ile Linux imajını ve Apple firmware'lerini derler"
    echo "  4. Geçici USB ağı üzerinden dahili NVMe SSD'ye Linux'u kalıcı olarak kurar"
    echo "  5. Kablosuz NVMe boot imajını paketler ve iPhone'u Linux ile başlatır!"
    echo ""
    echo -e "${YELLOW}${BOLD}Başlamadan Önce Gerekli Olanlar:${NC}"
    echo "  • iPhone 6s veya iPhone 6s Plus (Apple A9)"
    echo -e "  • ${BOLD}USB-A → Lightning${NC} kablosu (USB-C → Lightning kablo checkm8'de çalışmaz!)"
    echo "  • En az ~12 GB boş disk alanı ve internet bağlantısı (~15–25 dk sürer)"
    echo "  • Önemli verileriniz varsa mutlaka yedek alın!"
    echo ""

    # 1) Model
    echo -e "${BOLD}1) iPhone Modelinizi Seçin:${NC}"
    echo "   1) iPhone 6s (A9 — iPhone8,1) [Varsayılan]"
    echo "   2) iPhone 6s Plus (A9 — iPhone8,2)"
    read -r -p "   Seçiminiz [1]: " m_ans
    if [ "${m_ans:-1}" = "2" ]; then
        IPHONE_VARIANT="6splus"
    else
        IPHONE_VARIANT="6s"
    fi

    # 2) Kurulum Modu
    echo ""
    if [ "$forced_mode" = "dualboot" ]; then
        INSTALL_MODE="dualboot"
        info "Kurulum modu: Dual-Boot (iOS korunur)"
    else
        echo -e "${BOLD}2) Kurulum Modunu Seçin:${NC}"
        echo -e "   1) ${RED}${BOLD}iOS'u SİL ve Tüm Diski Linux Yap${NC} (~15 GB NVMe — 16 GB cihazlar için önerilen) [Varsayılan]"
        echo -e "   2) ${GREEN}Dual-Boot${NC} (iOS korunur, Orchard Resize APFS ile iOS yanına kurulur)"
        read -r -p "   Seçiminiz [1]: " mode_ans
        if [ "${mode_ans:-1}" = "2" ]; then
            INSTALL_MODE="dualboot"
        else
            INSTALL_MODE="wipe"
        fi
    fi

    # 3) Masaüstü Arayüzü
    echo ""
    echo -e "${BOLD}3) Masaüstü Arayüzünü (UI) Seçin:${NC}"
    echo "   1) KDE Plasma Desktop (Tam masaüstü + otomatik ekran klavyesi) [Varsayılan]"
    echo "   2) KDE Plasma Mobile  (Dokunmatik telefon arayüzü)"
    echo "   3) Phosh              (GNOME mobil telefon arayüzü)"
    echo "   4) XFCE4              (Hafif klasik masaüstü, düşük RAM)"
    echo "   5) Console            (Sadece terminal / sunucu)"
    read -r -p "   Seçiminiz [1]: " ui_ans
    case "${ui_ans:-1}" in
        2) PMOS_UI="plasma-mobile" ;;
        3) PMOS_UI="phosh" ;;
        4) PMOS_UI="xfce4" ;;
        5) PMOS_UI="console" ;;
        *) PMOS_UI="plasma-desktop" ;;
    esac

    # 4) Kullanıcı adı
    echo ""
    local default_user="${PMOS_USER:-iphone}"
    while true; do
        read -r -p "4) Linux kullanıcı adınız [${default_user}]: " u_ans
        PMOS_USER="${u_ans:-$default_user}"
        if [[ "$PMOS_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] && [ "$PMOS_USER" != "root" ]; then
            break
        fi
        warn "Geçersiz kullanıcı adı! Sadece küçük harf, rakam, '_' veya '-' kullanın (root olamaz)."
    done

    save_state

    echo ""
    echo -e "${GREEN}${BOLD}Seçilen Kurulum Özeti:${NC}"
    echo "  • Model        : iPhone ${IPHONE_VARIANT}"
    echo "  • Mod          : $( [ "$INSTALL_MODE" = "wipe" ] && echo "Sadece Linux (iOS silinir, ~15 GB NVMe)" || echo "Dual-Boot (iOS korunur)" )"
    echo "  • Arayüz (UI)  : ${PMOS_UI}"
    echo "  • Kullanıcı    : ${PMOS_USER}"
    echo ""
    read -r -p "Başlamak için Enter'a basın (İptal için Ctrl+C)..." _
}

# --- Yardımcı: pmbootstrap sarmalayıcı ---
create_pmbootstrap_wrapper() {
    cat > "$PMB_BIN" <<EOF
#!/usr/bin/env bash
export TMPDIR="${WORK_ROOT}/tmp"
export TEMP="${WORK_ROOT}/tmp"
export TMP="${WORK_ROOT}/tmp"
export XDG_CONFIG_HOME="${WORK_ROOT}/config"
export XDG_CACHE_HOME="${WORK_ROOT}/cache"
export XDG_DATA_HOME="${WORK_ROOT}/data"
exec python3 "${WORK_ROOT}/pmbootstrap_src/pmbootstrap.py" \\
    -c "${PMB_CFG}" \\
    "\$@"
EOF
    chmod +x "$PMB_BIN"
}

# --- remoteboot.sh Ubuntu 24.04 / Linux Mint 22 irecovery 1.0.0 yaması ---
patch_remoteboot_script() {
    local rb_script="${REMOTE_BOOT_DIR}/remoteboot.sh"
    [ -f "$rb_script" ] || { err "remoteboot.sh bulunamadı: $rb_script"; return 1; }

    if grep -q "PMOS_IPHONE6S_PATCH" "$rb_script"; then
        ok "remoteboot.sh irecovery uyumluluk yaması zaten mevcut."
        return 0
    fi

    info "Ubuntu 24.04 / Linux Mint 22 irecovery 1.0.0 CPID→MODEL yaması uygulanıyor..."
    python3 - "$rb_script" <<'PY'
import sys

path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    lines = f.read().splitlines()

patch_block = [
    '\t# PMOS_IPHONE6S_PATCH (Ubuntu 24.04 / Mint 22 irecovery 1.0.0 fallback)',
    '\tif [ -z "$MODEL" ] || [ -z "$PRODUCT" ]; then',
    '\t\t_CPID="$(irecovery -q 2>/dev/null | awk -F\': \' \'/^CPID:/ {print tolower($2)}\' | tr -d \'\\r\\n \')"',
    '\t\t_VARIANT="${PMOS_IPHONE_VARIANT:-6s}"',
    '\t\tif [ "$_VARIANT" = "6splus" ]; then',
    '\t\t\t[ -z "$PRODUCT" ] && PRODUCT="iPhone8,2"',
    '\t\t\tcase "$_CPID" in',
    '\t\t\t\t0x8003) [ -z "$MODEL" ] && MODEL="n66map" ;;',
    '\t\t\t\t*)      [ -z "$MODEL" ] && MODEL="n66ap" ;;',
    '\t\t\tesac',
    '\t\telse',
    '\t\t\t[ -z "$PRODUCT" ] && PRODUCT="iPhone8,1"',
    '\t\t\tcase "$_CPID" in',
    '\t\t\t\t0x8003) [ -z "$MODEL" ] && MODEL="n71map" ;;',
    '\t\t\t\t*)      [ -z "$MODEL" ] && MODEL="n71ap" ;;',
    '\t\t\tesac',
    '\t\tfi',
    '\t\techo "[iPhone6s Patch] CPID=${_CPID:-bilinmiyor} -> MODEL=${MODEL}, PRODUCT=${PRODUCT}" >&2',
    '\tfi',
]

out = []
patched = False
for line in lines:
    out.append(line)
    if not patched and line.strip().startswith('PRODUCT="$(irecovery'):
        out.extend(patch_block)
        patched = True

if patched:
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")
    print("remoteboot.sh yamalandı.")
else:
    sys.stderr.write("UYARI: PRODUCT satırı bulunamadı, yama atlandı.\n")
PY
    chmod +x "$rb_script"
}

# --- ADIM 1/5: Host Araçları, pmbootstrap, remote_boot ve Orchard Bileşenleri ---
step_setup_tools() {
    header "ADIM 1/5: Gerekli Araçlar, pmbootstrap, remote_boot ve Orchard Sürücüleri"

    # 1) APT paketleri (sadece eksik olanları kurar, cache WORK_ROOT içinde)
    local req_pkgs=(
        git curl ca-certificates python3 openssl kpartx usbutils
        build-essential pkg-config libusb-1.0-0-dev libssl-dev clang
        irecovery cpio gzip xxd openssh-client
    )
    local missing_pkgs=()
    for pkg in "${req_pkgs[@]}"; do
        if ! dpkg -s "$pkg" >/dev/null 2>&1; then
            missing_pkgs+=("$pkg")
        fi
    done

    if [ "${#missing_pkgs[@]}" -gt 0 ]; then
        info "Eksik sistem paketleri kuruluyor: ${missing_pkgs[*]}"
        local apt_opts=(
            -o "Dir::Cache::archives=${WORK_ROOT}/apt/archives"
            -o "Dir::State::lists=${WORK_ROOT}/apt/lists"
            -o "APT::Sandbox::User=root"
            -o "APT::Install-Recommends=false"
        )
        sudo apt-get "${apt_opts[@]}" update
        sudo apt-get "${apt_opts[@]}" install -y "${missing_pkgs[@]}"
        rm -f "${WORK_ROOT}/apt/archives/"*.deb 2>/dev/null || true
    fi
    ok "Tüm sistem paketleri hazır."

    # 2) pmbootstrap v3
    if [ ! -d "${WORK_ROOT}/pmbootstrap_src/.git" ]; then
        info "pmbootstrap indiriliyor..."
        if ! git clone --depth 1 https://gitlab.postmarketos.org/postmarketOS/pmbootstrap.git "${WORK_ROOT}/pmbootstrap_src"; then
            warn "gitlab.postmarketos.org erişilemedi, gitlab.nura.eco deneniyor..."
            git clone --depth 1 https://gitlab.nura.eco/nura/pmbootstrap.git "${WORK_ROOT}/pmbootstrap_src"
        fi
    fi
    create_pmbootstrap_wrapper
    ok "pmbootstrap hazır: $("$PMB_BIN" --version 2>/dev/null || echo 'OK')"

    # 3) Standalone ipsw
    if [ ! -x "${WORK_ROOT}/bin/ipsw" ]; then
        info "ipsw aracı indiriliyor..."
        local ipsw_tag ipsw_ver ipsw_url
        ipsw_tag="$(curl -fsSL https://api.github.com/repos/blacktop/ipsw/releases/latest 2>/dev/null \
            | python3 -c 'import sys, json; print(json.load(sys.stdin).get("tag_name", ""))' 2>/dev/null || true)"
        [ -n "$ipsw_tag" ] || ipsw_tag="v3.1.714"
        ipsw_ver="${ipsw_tag#v}"
        ipsw_url="https://github.com/blacktop/ipsw/releases/download/${ipsw_tag}/ipsw_${ipsw_ver}_linux_x86_64.tar.gz"
        curl -fL -o "${WORK_ROOT}/tmp/ipsw.tar.gz" "$ipsw_url"
        tar -xzf "${WORK_ROOT}/tmp/ipsw.tar.gz" -C "${WORK_ROOT}/tmp" ipsw
        install -m 0755 "${WORK_ROOT}/tmp/ipsw" "${WORK_ROOT}/bin/ipsw"
        rm -f "${WORK_ROOT}/tmp/ipsw.tar.gz" "${WORK_ROOT}/tmp/ipsw"
    fi
    ok "ipsw hazır."

    # 4) HoolockLinux/remote_boot
    if [ ! -d "${REMOTE_BOOT_DIR}/.git" ]; then
        info "HoolockLinux/remote_boot indiriliyor..."
        GIT_CONFIG_COUNT=1 \
        GIT_CONFIG_KEY_0="url.https://github.com/.insteadOf" \
        GIT_CONFIG_VALUE_0="git@github.com:" \
        git clone --recursive https://github.com/HoolockLinux/remote_boot "$REMOTE_BOOT_DIR"
    fi
    patch_remoteboot_script

    if [ ! -x "${REMOTE_BOOT_DIR}/gaster/gaster" ] && [ ! -f "${REMOTE_BOOT_DIR}/.built_ok" ]; then
        info "remote_boot derleniyor (./remoteboot.sh build)..."
        (
            cd "$REMOTE_BOOT_DIR"
            env "PATH=$PATH" "TMPDIR=$TMPDIR" ./remoteboot.sh build
        )
        touch "${REMOTE_BOOT_DIR}/.built_ok"
    fi
    ok "remote_boot derlendi ve hazır."

    # 5) Orchard Linux kernel bileşenleri + cihaz reçeteleri + CLI
    if [ ! -f "${ORCHARD_KDIR}/components/kernel/Image.gz" ]; then
        info "Orchard apple-16k kernel bileşenleri (${ORCHARD_VER}) indiriliyor..."
        mkdir -p "$ORCHARD_KDIR"
        curl -fL -o "${ORCHARD_DIR}/apple-16k-components.tar.gz" \
            "https://github.com/OrchardLinux/orchard/releases/download/${ORCHARD_VER}/apple-16k-components.tar.gz"
        tar -xzf "${ORCHARD_DIR}/apple-16k-components.tar.gz" -C "$ORCHARD_KDIR"
        rm -f "${ORCHARD_DIR}/apple-16k-components.tar.gz"
    fi
    ok "Orchard apple-16k çekirdeği hazır."

    if [ ! -f "${ORCHARD_SRC}/devices/n71m/firmware.json" ]; then
        info "Orchard cihaz reçeteleri (${ORCHARD_VER}) indiriliyor..."
        mkdir -p "$ORCHARD_SRC"
        curl -fL -o "${ORCHARD_DIR}/orchard-source.tar.gz" \
            "https://github.com/OrchardLinux/orchard/releases/download/${ORCHARD_VER}/orchard-source.tar.gz"
        tar -xzf "${ORCHARD_DIR}/orchard-source.tar.gz" -C "$ORCHARD_SRC"
        rm -f "${ORCHARD_DIR}/orchard-source.tar.gz"
    fi
    ok "Orchard cihaz reçeteleri hazır."

    if [ ! -x "$ORCHARD_BIN" ]; then
        info "Orchard CLI (${TOOLS_VER}) indiriliyor..."
        curl -fL -o "$ORCHARD_BIN" \
            "https://github.com/OrchardLinux/tools/releases/download/${TOOLS_VER}/orchard-linux-x86_64"
        chmod +x "$ORCHARD_BIN"
    fi
    ok "Orchard CLI hazır."
}

# --- ADIM 2/5: DFU Ön Hazırlık (iBSS/iBEC) + Dual-Boot ise Resize APFS ---
step_prep_device() {
    header "ADIM 2/5: iPhone DFU Ön Hazırlık ve Donanım Algılama"

    local need_prep=1
    if ls "${REMOTE_BOOT_DIR}/cache/"*iBSS* >/dev/null 2>&1 || ls "${REMOTE_BOOT_DIR}/cache/"*ibss* >/dev/null 2>&1; then
        ok "Önceki DFU ön hazırlık önbelleği bulundu (${REMOTE_BOOT_DIR}/cache)."
        read -r -p "Bu adımı atlayıp devam edelim mi? (E/h): " skip_prep
        if [[ ! "$skip_prep" =~ ^[hHnN]$ ]]; then
            need_prep=0
        fi
    fi

    if [ "$need_prep" -eq 1 ]; then
        wait_for_dfu "ADIM 2/5: Ön Hazırlık İçin iPhone'u DFU Moduna Alın (1/3)"
        info "Apple iBSS/iBEC boot dosyaları hazırlanıyor (./remoteboot.sh prep)..."
        (
            cd "$REMOTE_BOOT_DIR"
            sudo env "PATH=$PATH" "TMPDIR=$TMPDIR" "PMOS_IPHONE_VARIANT=$IPHONE_VARIANT" ./remoteboot.sh prep
        )
        ok "DFU ön hazırlık tamamlandı! Algılanan board: $(detect_board)"
    fi

    if [ "${INSTALL_MODE:-wipe}" = "dualboot" ]; then
        step_resize_apfs
    fi
}

# --- Dual-Boot Yardımcısı: Orchard Resize APFS ---
step_resize_apfs() {
    header "Dual-Boot: iOS Yanından Güvenli Boş Alan Açma (Resize APFS)"
    step_box "Resize APFS Nasıl Çalışır?" \
        "• Bu işlem iOS verilerinizi SİLMEZ; sadece APFS bölümünü küçültür." \
        "• Payload gönderilince iPhone iOS'a açılır ve Ana Ekranda ${BOLD}'Resize APFS'${NC} uygulaması çıkar." \
        "• Uygulamayı açıp Linux için en az ${BOLD}6 GB${NC} boş alan ayırın, işlem bitince bu terminale dönün."

    read -r -p "Daha önce Resize APFS yaptıysanız atlamak için 'a', yapmak için Enter'a basın: " r_ans
    if [[ "$r_ans" =~ ^[aAsS]$ ]]; then
        info "Resize APFS adımı atlandı."
        return 0
    fi

    wait_for_dfu "Resize APFS Göndermek İçin iPhone'u DFU Moduna Alın"
    info "orchard resize çalıştırılıyor..."
    sudo env "PATH=$PATH" "TMPDIR=$TMPDIR" "$ORCHARD_BIN" resize \
        --data "$ORCHARD_SRC" \
        --cache "$ORCHARD_CACHE"

    echo ""
    ok "Resize APFS gönderildi!"
    step_box "Şimdi Telefonunuzda Şunları Yapın" \
        "1. iPhone kilidini açın ve Ana Ekrandaki ${BOLD}'Resize APFS'${NC} uygulamasını açın." \
        "2. Linux için en az ${BOLD}6 GB${NC} (önerilen 8 GB+) boş alan ayırın." \
        "3. İşlem tamamlandıktan sonra bu pencereye dönüp Enter'a basın."
    read -r -p "Resize APFS işlemini tamamladığınızda Enter'a basın..." _
}

# --- Yardımcı: Rootfs içine Orchard kernel modülleri, firmware, Xorg & OSK ayarları ---
install_into_rootfs() {
    local target_root="$1"
    local label="$2"
    local krel="$3"
    local orchard_mod_dir="$4"
    local fw_src_dir="$5"

    local mod_dest fw_dest usr_lib_dest
    if [ -L "${target_root}/lib" ]; then
        mod_dest="${target_root}/usr/lib/modules"
        fw_dest="${target_root}/usr/lib/firmware"
    else
        mod_dest="${target_root}/lib/modules"
        fw_dest="${target_root}/lib/firmware"
    fi
    usr_lib_dest="${target_root}/usr/lib"

    info "[${label}] Orchard kernel modülleri kopyalanıyor (${krel})..."
    sudo mkdir -p "$mod_dest" "$fw_dest"
    sudo rm -rf "${mod_dest:?}/${krel}"
    sudo cp -a "${orchard_mod_dir}" "${mod_dest}/"

    info "[${label}] Apple donanım firmware'leri kopyalanıyor..."
    sudo cp -a "${fw_src_dir}/." "${fw_dest}/"

    if [ -f "${ORCHARD_SRC}/system/regulatory/regulatory.db" ]; then
        sudo cp -f "${ORCHARD_SRC}/system/regulatory/regulatory.db" "${fw_dest}/"
        [ -f "${ORCHARD_SRC}/system/regulatory/regulatory.db.p7s" ] && \
            sudo cp -f "${ORCHARD_SRC}/system/regulatory/regulatory.db.p7s" "${fw_dest}/"
    fi

    local sys_def="${ORCHARD_SRC}/system/defaults"
    if [ -d "${sys_def}/usr/lib/orchard" ]; then
        sudo mkdir -p "${usr_lib_dest}/orchard"
        sudo cp -a "${sys_def}/usr/lib/orchard/." "${usr_lib_dest}/orchard/"
    fi
    if [ -d "${sys_def}/usr/lib/udev/rules.d" ]; then
        sudo mkdir -p "${usr_lib_dest}/udev/rules.d"
        sudo cp -a "${sys_def}/usr/lib/udev/rules.d/." "${usr_lib_dest}/udev/rules.d/"
    fi
    if [ -d "${sys_def}/usr/share/alsa/ucm2" ]; then
        sudo mkdir -p "${target_root}/usr/share/alsa/ucm2"
        sudo cp -a "${sys_def}/usr/share/alsa/ucm2/." "${target_root}/usr/share/alsa/ucm2/"
    fi
    if [ -d "${sys_def}/usr/lib/NetworkManager/conf.d" ]; then
        sudo mkdir -p "${usr_lib_dest}/NetworkManager/conf.d"
        sudo cp -a "${sys_def}/usr/lib/NetworkManager/conf.d/." "${usr_lib_dest}/NetworkManager/conf.d/"
    fi
    if [ -f "${sys_def}/usr/lib/tmpfiles.d/30-orchard-battery-poll.conf" ]; then
        sudo mkdir -p "${usr_lib_dest}/tmpfiles.d"
        sudo cp -f "${sys_def}/usr/lib/tmpfiles.d/30-orchard-battery-poll.conf" "${usr_lib_dest}/tmpfiles.d/"
    fi

    # Dokunmatik (apple_z2) ve Wi-Fi (brcmfmac) modüllerini açılışta zorla yükle
    sudo mkdir -p "${target_root}/etc/modules-load.d"
    cat <<'EOF' | sudo tee "${target_root}/etc/modules-load.d/orchard-iphone6s.conf" >/dev/null
apple_z2
brcmfmac
EOF

    # XFCE / X11 varsa çift DRM kartı (powervr + apple-adbe) çakışma düzeltmesini yaz
    if sudo test -x "${target_root}/usr/bin/Xorg" || sudo test -x "${target_root}/usr/bin/startxfce4"; then
        sudo mkdir -p "${target_root}/etc/X11/xorg.conf.d"
        cat <<'EOF' | sudo tee "${target_root}/etc/X11/xorg.conf.d/99-apple-adbe.conf" >/dev/null
Section "ServerFlags"
    Option "AutoAddGPU" "false"
EndSection

Section "Device"
    Identifier "AppleADBE"
    Driver "modesetting"
    Option "kmsdev" "/dev/dri/card1"
    Option "AccelMethod" "none"
EndSection
EOF
        info "[${label}] Xorg çift-DRM (apple-adbe) yapılandırması eklendi."
    fi

    # KDE Plasma Desktop varsa ekran klavyesini (plasma-keyboard / maliit-keyboard) otomatik etkinleştir
    local osk_desktop=""
    if sudo test -f "${target_root}/usr/share/applications/org.kde.plasma.keyboard.desktop"; then
        osk_desktop="/usr/share/applications/org.kde.plasma.keyboard.desktop"
    elif sudo test -f "${target_root}/usr/share/applications/com.github.maliit.keyboard.desktop"; then
        osk_desktop="/usr/share/applications/com.github.maliit.keyboard.desktop"
    fi

    if [ -n "$osk_desktop" ]; then
        sudo mkdir -p "${target_root}/etc/xdg"
        cat <<EOF | sudo tee "${target_root}/etc/xdg/kwinrc" >/dev/null
[Wayland]
InputMethod=${osk_desktop}
EOF
        local p_user
        p_user="$(detect_pmos_user)"
        if sudo test -d "${target_root}/home/${p_user}"; then
            sudo mkdir -p "${target_root}/home/${p_user}/.config"
            if ! sudo grep -q "InputMethod=" "${target_root}/home/${p_user}/.config/kwinrc" 2>/dev/null; then
                cat <<EOF | sudo tee -a "${target_root}/home/${p_user}/.config/kwinrc" >/dev/null

[Wayland]
InputMethod=${osk_desktop}
EOF
            fi
            local uid_gid
            uid_gid="$(sudo awk -F: -v u="$p_user" '$1==u {print $3":"$4}' "${target_root}/etc/passwd" 2>/dev/null || true)"
            [ -n "$uid_gid" ] && sudo chown -R "$uid_gid" "${target_root}/home/${p_user}/.config"
        fi
        info "[${label}] Plasma masaüstü ekran klavyesi etkinleştirildi (${osk_desktop})."
    fi

    ok "[${label}] Orchard sürücüleri, firmware ve masaüstü ayarları entegre edildi."
}

# --- Yardımcı: Alpine edge reposunda Plasma sanal klavye paketini tespit et ---
detect_plasma_osk_pkg() {
    local idx="${TMPDIR}/alpine_community_index.tar.gz"
    if curl -fsSL --max-time 15 \
        "https://dl-cdn.alpinelinux.org/alpine/edge/community/aarch64/APKINDEX.tar.gz" \
        -o "$idx" 2>/dev/null; then
        local found=""
        if tar -xOzf "$idx" APKINDEX 2>/dev/null | grep -qx "P:plasma-keyboard"; then
            found="plasma-keyboard"
        elif tar -xOzf "$idx" APKINDEX 2>/dev/null | grep -qx "P:maliit-keyboard"; then
            found="maliit-keyboard"
        fi
        rm -f "$idx"
        echo "$found"
    fi
}

# --- ADIM 3/5: postmarketOS İmajını Derle + Orchard Sürücülerini & Firmware'leri Göm ---
step_build_and_integrate() {
    header "ADIM 3/5: Linux Sistem İmajı Derleme + Orchard Sürücü Entegrasyonu"

    local active_work="${PMB_WORK}"
    local rootfs_img="${active_work}/chroot_native/home/pmos/rootfs/apple-idevice.img"
    local netboot_img="${active_work}/images_netboot/apple-idevice.img"
    local chroot_rootfs="${active_work}/chroot_rootfs_apple-idevice"

    local need_build=1
    if [ -f "$rootfs_img" ] || [ -f "$netboot_img" ]; then
        ok "Mevcut bir postmarketOS rootfs imajı zaten var!"
        read -r -p "Mevcut imajı yeniden kullanalım mı (hızlı)? (E/h): " reuse_ans
        if [[ ! "$reuse_ans" =~ ^[hHnN]$ ]]; then
            need_build=0
        fi
    fi

    if [ "$need_build" -eq 1 ]; then
        local extra_pkgs="e2fsprogs,sfdisk,rsync"
        if [ "${PMOS_UI:-plasma-desktop}" = "plasma-desktop" ]; then
            info "KDE Plasma Desktop için ekran klavyesi paketi kontrol ediliyor..."
            local osk_pkg
            osk_pkg="$(detect_plasma_osk_pkg || true)"
            if [ -n "$osk_pkg" ]; then
                extra_pkgs="${extra_pkgs},${osk_pkg}"
                ok "Ekran klavyesi paketi eklenecek: ${osk_pkg}"
            else
                warn "Ekran klavyesi paketi otomatik tespit edilemedi; kurulum sonrası apk ile eklenebilir."
            fi
        fi

        # pmbootstrap_v3.cfg ön doldurma (kullanıcı neredeyse tüm sorularda Enter'a basar)
        if [ ! -f "$PMB_CFG" ]; then
            cat > "$PMB_CFG" <<EOF
[pmbootstrap]
work = ${PMB_WORK}
device = apple-idevice
kernel = 16k
ui = ${PMOS_UI:-plasma-desktop}
user = ${PMOS_USER:-iphone}
hostname = iphone6s-linux
extra_packages = ${extra_pkgs}
EOF
        else
            "$PMB_BIN" config work "$PMB_WORK" || true
            "$PMB_BIN" config device "apple-idevice" || true
            "$PMB_BIN" config kernel "16k" || true
            "$PMB_BIN" config ui "${PMOS_UI:-plasma-desktop}" || true
            "$PMB_BIN" config user "${PMOS_USER:-iphone}" || true
            "$PMB_BIN" config extra_packages "$extra_pkgs" || true
        fi

        step_box "pmbootstrap init Ayarları (Ön Dolduruldu!)" \
            "Tüm temel ayarlar otomatik dolduruldu. Çoğu soruda sadece ${GREEN}${BOLD}Enter${NC} tuşuna basın!" \
            "Yalnızca şu değerlerin seçili olduğunu doğrulayın:" \
            "  • Work path       : ${GREEN}${PMB_WORK}${NC}" \
            "  • Channel         : ${GREEN}edge${NC} (Plasma için ${GREEN}systemd-edge${NC} veya systemd=yes)" \
            "  • Vendor / Device : ${GREEN}apple${NC} / ${GREEN}idevice${NC}" \
            "  • Kernel          : ${GREEN}16k${NC} ${RED}<-- ÇOK ÖNEMLİ!${NC}" \
            "  • User interface  : ${GREEN}${PMOS_UI:-plasma-desktop}${NC}" \
            "  • Username        : ${GREEN}${PMOS_USER:-iphone}${NC}"

        read -r -p "Hazırsanız Enter'a basın (pmbootstrap init başlayacak)..." _
        "$PMB_BIN" init

        # Güvenlik kontrolleri: work path, device, kernel, extra_packages
        "$PMB_BIN" config work "$PMB_WORK"
        "$PMB_BIN" config device "apple-idevice"
        "$PMB_BIN" config kernel "16k"
        "$PMB_BIN" config extra_packages "$extra_pkgs"

        PMOS_USER="$("$PMB_BIN" config user 2>/dev/null || echo "${PMOS_USER:-iphone}")"
        PMOS_UI="$("$PMB_BIN" config ui 2>/dev/null || echo "${PMOS_UI:-plasma-desktop}")"
        save_state

        step_box "Linux Şifresi Belirleme" \
            "Birazdan ${BOLD}pmbootstrap install${NC} sizden Linux kullanıcı şifrenizi (${GREEN}${PMOS_USER}${NC}) belirlemenizi isteyecek." \
            "${YELLOW}Bu şifreyi unutmayın — kurulum sırasında SSH ve telefon giriş ekranında kullanacaksınız!${NC}"

        "$PMB_BIN" --extra-space 1000 install --no-sparse
        "$PMB_BIN" initfs hook_add netboot
    fi

    # Güncel rootfs imajını netboot klasörüne senkronize et (eski UI kalıntısı hatasını önler!)
    active_work="$("$PMB_BIN" config work 2>/dev/null || echo "$PMB_WORK")"
    rootfs_img="${active_work}/chroot_native/home/pmos/rootfs/apple-idevice.img"
    netboot_img="${active_work}/images_netboot/apple-idevice.img"
    chroot_rootfs="${active_work}/chroot_rootfs_apple-idevice"

    if [ -f "$rootfs_img" ]; then
        info "Güncel rootfs imajı Netboot dizinine senkronize ediliyor..."
        sudo mkdir -p "${active_work}/images_netboot"
        sudo cp -f "$rootfs_img" "$netboot_img"
    fi

    if [ ! -f "$netboot_img" ]; then
        err "apple-idevice.img oluşturulamadı! Beklenen yol: $netboot_img"
        exit 1
    fi

    # Board için Apple firmware çıkar (dokunmatik, Wi-Fi, BT, ses, AOP, GPU)
    local board_name
    board_name="$(detect_board)"
    info "${board_name} için Apple donanım firmware'leri çıkarılıyor (~30 MB)..."
    "$ORCHARD_BIN" fw build \
        --type peripheral \
        --data "$ORCHARD_SRC" \
        --cache "$ORCHARD_CACHE" \
        --skip-unsupported \
        --out "$ORCHARD_FW_OUT" \
        "$board_name"

    local fw_src_dir=""
    if [ -d "${ORCHARD_FW_OUT}/lib/firmware" ]; then
        fw_src_dir="${ORCHARD_FW_OUT}/lib/firmware"
    elif [ -d "${ORCHARD_FW_OUT}/usr/lib/firmware" ]; then
        fw_src_dir="${ORCHARD_FW_OUT}/usr/lib/firmware"
    elif [ -d "${ORCHARD_FW_OUT}/apple" ] || [ -d "${ORCHARD_FW_OUT}/brcm" ]; then
        fw_src_dir="${ORCHARD_FW_OUT}"
    else
        err "Çıkarılan firmware klasörü bulunamadı: $ORCHARD_FW_OUT"
        exit 1
    fi
    ok "$(find "$fw_src_dir" -type f | wc -l) adet Apple firmware dosyası hazır (${board_name})."

    # Orchard kernel bilgilerini bul
    local krel orchard_mod_dir orchard_image orchard_dtb_dir
    krel="$(cat "${ORCHARD_KDIR}/components/kernel/kernel.release" 2>/dev/null || basename "$(find "${ORCHARD_KDIR}/components/kernel/lib/modules" -mindepth 1 -maxdepth 1 -type d | head -n1)")"
    orchard_mod_dir="${ORCHARD_KDIR}/components/kernel/lib/modules/${krel}"
    orchard_image="${ORCHARD_KDIR}/components/kernel/Image.gz"
    orchard_dtb_dir="${ORCHARD_KDIR}/components/kernel/dtbs"

    # Netboot imajını bağla ve Orchard sürücü/firmware'lerini içine göm
    if pgrep -f "nbd-server|netboot serve" >/dev/null 2>&1; then
        warn "Çalışan eski nbd-server durduruluyor..."
        sudo pkill -f "nbd-server" 2>/dev/null || true
        sleep 1
    fi

    local nb_mnt="${TMPDIR}/mnt_nb_rootfs"
    local loop_dev=""
    mkdir -p "$nb_mnt"
    loop_dev="$(sudo losetup --find --show --partscan "$netboot_img")"
    sleep 1
    if [ ! -b "${loop_dev}p2" ]; then
        sudo partprobe "$loop_dev" 2>/dev/null || true
        sleep 1
    fi
    if [ ! -b "${loop_dev}p2" ]; then
        sudo losetup -d "$loop_dev"
        loop_dev="$(sudo losetup --find --show --partscan --sector-size 4096 "$netboot_img")"
        sleep 1
    fi
    if [ ! -b "${loop_dev}p2" ]; then
        sudo losetup -d "$loop_dev" 2>/dev/null || true
        err "${loop_dev}p2 rootfs bölümü bulunamadı!"
        exit 1
    fi

    sudo mount "${loop_dev}p2" "$nb_mnt"
    install_into_rootfs "$nb_mnt" "Netboot apple-idevice.img" "$krel" "$orchard_mod_dir" "$fw_src_dir"
    sync
    sudo umount "$nb_mnt"
    sudo losetup -d "$loop_dev"

    if [ -d "$chroot_rootfs" ]; then
        install_into_rootfs "$chroot_rootfs" "chroot_rootfs" "$krel" "$orchard_mod_dir" "$fw_src_dir"
    fi

    # 1) Geçici Netboot boot imajını paketle (m1n1-linux.macho)
    pack_netboot_macho "$chroot_rootfs" "$orchard_image" "$orchard_dtb_dir"
    # 2) Kalıcı kablosuz NVMe boot imajını paketle (m1n1-pmos-nvme.macho)
    pack_nvme_macho "$chroot_rootfs" "$krel" "$orchard_mod_dir" "$orchard_image" "$orchard_dtb_dir"
}

# --- Yardımcı: Geçici Netboot m1n1-linux.macho Paketle ---
pack_netboot_macho() {
    local chroot_rootfs="$1"
    local orchard_image="$2"
    local orchard_dtb_dir="$3"

    info "Geçici Netboot imajı paketleniyor (m1n1-linux.macho)..."
    local initfs="${chroot_rootfs}/boot/initramfs"
    if ! sudo test -e "$initfs"; then
        initfs="$(sudo find "${chroot_rootfs}/boot" -maxdepth 1 -name 'initramfs*' ! -name '*extra*' | head -n1 || true)"
    fi
    if [ -z "$initfs" ] || ! sudo test -e "$initfs"; then
        err "postmarketOS Netboot initramfs bulunamadı (${chroot_rootfs}/boot)!"
        exit 1
    fi

    local use_m1n1="${ORCHARD_KDIR}/components/quiet/m1n1-idevice.macho"
    local use_stub="${ORCHARD_KDIR}/components/quiet/monitor-stub.macho"
    if [ ! -f "$use_m1n1" ] || ! grep -a -q "m1n1_initramfs" "$use_m1n1"; then
        use_m1n1="${chroot_rootfs}/usr/share/m1n1/m1n1-idevice.macho"
        use_stub="${chroot_rootfs}/usr/share/m1n1/idevice-monitor-stub.macho"
    fi

    local dtb_files=()
    shopt -s nullglob
    dtb_files=(
        "${orchard_dtb_dir}"/s8000-n71.dtb
        "${orchard_dtb_dir}"/s8003-n71m.dtb
        "${orchard_dtb_dir}"/s8000-n66.dtb
        "${orchard_dtb_dir}"/s8003-n66m.dtb
    )
    shopt -u nullglob

    local initfs_size netboot_cmdline
    initfs_size="$(sudo stat -L --printf='%s' "$initfs")"
    netboot_cmdline="${PMOS_NETBOOT_CMDLINE:-console=tty0 pmos_display=lcd fbcon=rotate:0 plymouth.enable=0}"

    {
        sudo cat "$use_m1n1"
        python3 -c "import sys; sys.stdout.buffer.write(b'm1n1_initramfs' + int(${initfs_size}).to_bytes(4, 'little'))"
        sudo cat "$initfs"
        cat "$orchard_image"
        cat "${dtb_files[@]}"
        printf 'chosen.bootargs=%s\n' "$netboot_cmdline"
    } > "$OUT_NETBOOT_MACHO"

    sudo cp -f "$use_stub" "$OUT_STUB"
    sudo chown "$(id -u):$(id -g)" "$OUT_NETBOOT_MACHO" "$OUT_STUB"
    ok "Netboot imajı hazır: $OUT_NETBOOT_MACHO ($(du -h "$OUT_NETBOOT_MACHO" | awk '{print $1}'))"
}

# --- Yardımcı: Kalıcı NVMe Initramfs + m1n1-pmos-nvme.macho Paketle ---
pack_nvme_macho() {
    local chroot_rootfs="${1:-${PMB_WORK}/chroot_rootfs_apple-idevice}"
    local krel="${2:-$(cat "${ORCHARD_KDIR}/components/kernel/kernel.release" 2>/dev/null || basename "$(find "${ORCHARD_KDIR}/components/kernel/lib/modules" -mindepth 1 -maxdepth 1 -type d | head -n1)")}"
    local orchard_mod_dir="${3:-${ORCHARD_KDIR}/components/kernel/lib/modules/${krel}}"
    local orchard_image="${4:-${ORCHARD_KDIR}/components/kernel/Image.gz}"
    local orchard_dtb_dir="${5:-${ORCHARD_KDIR}/components/kernel/dtbs}"

    info "Kablosuz NVMe initramfs + m1n1-pmos-nvme.macho paketleniyor..."

    local bb_bin="${ORCHARD_KDIR}/components/boot/busybox"
    local need_alpine_bb=0
    if [ ! -x "$bb_bin" ]; then
        need_alpine_bb=1
    else
        for app in switch_root insmod blkid; do
            strings "$bb_bin" | grep -qx "$app" || need_alpine_bb=1
        done
    fi

    if [ "$need_alpine_bb" -eq 1 ]; then
        bb_bin="${ORCHARD_DIR}/busybox.static"
        if [ ! -x "$bb_bin" ]; then
            info "Alpine ARM64 busybox-static indiriliyor (~1 MB)..."
            local alpine_mirror="https://dl-cdn.alpinelinux.org/alpine/latest-stable/main/aarch64"
            local bb_apk
            bb_apk="$(curl -fsSL "${alpine_mirror}/" | grep -oE 'busybox-static-[0-9][^"<> ]*\.apk' | sort -uV | tail -n1)"
            curl -fL -o "${TMPDIR}/${bb_apk}" "${alpine_mirror}/${bb_apk}"
            mkdir -p "${TMPDIR}/bb_extract"
            tar -xzf "${TMPDIR}/${bb_apk}" -C "${TMPDIR}/bb_extract" 2>/dev/null || true
            install -m 0755 "${TMPDIR}/bb_extract/bin/busybox.static" "$bb_bin"
            rm -rf "${TMPDIR}/${bb_apk}" "${TMPDIR}/bb_extract"
        fi
    fi

    local init_root="${TMPDIR}/initramfs_nvme_root"
    rm -rf "$init_root"
    mkdir -p "${init_root}"/{bin,sbin,proc,sys,dev,newroot,etc,"lib/modules/${krel}"}
    install -m 0755 "$bb_bin" "${init_root}/bin/busybox"

    local load_order
    load_order="$(python3 - "$orchard_mod_dir" "${init_root}/lib/modules/${krel}" <<'PY'
import os, shutil, sys

src_dir, dst_dir = sys.argv[1], sys.argv[2]
dep_file = os.path.join(src_dir, "modules.dep")

deps_map = {}
with open(dep_file, "r", encoding="utf-8") as f:
    for line in f:
        line = line.strip()
        if not line or ":" not in line:
            continue
        mod, rest = line.split(":", 1)
        deps_map[mod.strip()] = [d for d in rest.strip().split() if d]

seeds = []
for m in deps_map:
    base = os.path.basename(m)
    if any(k in base for k in ("nvme-apple", "nvme-core", "nvme.ko", "apple-sart", "apple-dart", "apple-rtkit", "apple-mailbox")):
        seeds.append(m)

visited, seen = [], set()
def visit(m):
    if m in seen:
        return
    seen.add(m)
    for d in deps_map.get(m, []):
        visit(d)
    visited.append(m)

for s in seeds:
    visit(s)

for rel in visited:
    src = os.path.join(src_dir, rel)
    dst = os.path.join(dst_dir, rel)
    if os.path.exists(src):
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copy2(src, dst)

for meta in ("modules.dep", "modules.dep.bin", "modules.alias", "modules.alias.bin",
             "modules.builtin", "modules.builtin.bin", "modules.order", "modules.symbols"):
    p = os.path.join(src_dir, meta)
    if os.path.exists(p):
        shutil.copy2(p, os.path.join(dst_dir, meta))

print(" ".join(visited))
PY
)"

    cat > "${init_root}/init" <<EOF
#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/bin:/sbin

mount -t proc proc /proc
mount -t sysfs sys /sys
mount -t devtmpfs dev /dev

echo ""
echo "=== iPhone 6s Linux (NVMe Tethered Boot) ==="
echo "[init] Apple NVMe modulleri yukleniyor..."

KREL="${krel}"
for mod in ${load_order}; do
    [ -f "/lib/modules/\${KREL}/\${mod}" ] && insmod "/lib/modules/\${KREL}/\${mod}" 2>/dev/null || true
done
modprobe nvme-apple 2>/dev/null || true

echo "[init] LABEL=pmOS_root bekleniyor..."
ROOT_DEV=""
i=0
while [ "\$i" -lt 40 ]; do
    ROOT_DEV="\$(findfs LABEL=pmOS_root 2>/dev/null || blkid 2>/dev/null | grep 'LABEL=\"pmOS_root\"' | cut -d: -f1 | head -n1 || true)"
    [ -n "\$ROOT_DEV" ] && [ -b "\$ROOT_DEV" ] && break
    sleep 0.5
    i=\$((i + 1))
done

if [ -z "\$ROOT_DEV" ]; then
    echo "[HATA] LABEL=pmOS_root bulunamadi!"
    ls -la /dev/nvme* 2>/dev/null || true
    blkid 2>/dev/null || true
    exec /bin/sh
fi

echo "[init] Bulundu: \$ROOT_DEV -> /newroot baglaniyor..."
mount -t ext4 -o rw "\$ROOT_DEV" /newroot || exec /bin/sh

mount --move /dev /newroot/dev 2>/dev/null || umount /dev 2>/dev/null || true
umount /proc /sys 2>/dev/null || true

exec switch_root /newroot /sbin/init
EOF
    chmod +x "${init_root}/init"

    (
        cd "$init_root"
        find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9 > "$OUT_NVME_INITFS"
    )
    rm -rf "$init_root"

    local dtb_files=()
    shopt -s nullglob
    dtb_files=(
        "${orchard_dtb_dir}"/s8000-n71.dtb
        "${orchard_dtb_dir}"/s8003-n71m.dtb
        "${orchard_dtb_dir}"/s8000-n66.dtb
        "${orchard_dtb_dir}"/s8003-n66m.dtb
    )
    shopt -u nullglob

    local use_m1n1="${ORCHARD_KDIR}/components/quiet/m1n1-idevice.macho"
    local use_stub="${ORCHARD_KDIR}/components/quiet/monitor-stub.macho"
    if [ ! -f "$use_m1n1" ] || ! grep -a -q "m1n1_initramfs" "$use_m1n1"; then
        use_m1n1="${chroot_rootfs}/usr/share/m1n1/m1n1-idevice.macho"
        use_stub="${chroot_rootfs}/usr/share/m1n1/idevice-monitor-stub.macho"
    fi

    local initfs_size nvme_cmdline
    initfs_size="$(stat -L --printf='%s' "$OUT_NVME_INITFS")"
    nvme_cmdline="${PMOS_NVME_CMDLINE:-console=tty0 pmos_display=lcd fbcon=rotate:0 plymouth.enable=0 root=LABEL=pmOS_root rw}"

    {
        sudo cat "$use_m1n1"
        python3 -c "import sys; sys.stdout.buffer.write(b'm1n1_initramfs' + int(${initfs_size}).to_bytes(4, 'little'))"
        cat "$OUT_NVME_INITFS"
        cat "$orchard_image"
        cat "${dtb_files[@]}"
        printf 'chosen.bootargs=%s\n' "$nvme_cmdline"
    } > "$OUT_NVME_MACHO"

    sudo cp -f "$use_stub" "$OUT_STUB"
    sudo chown "$(id -u):$(id -g)" "$OUT_NVME_MACHO" "$OUT_STUB"
    ok "Kablosuz NVMe boot imajı hazır: $OUT_NVME_MACHO ($(du -h "$OUT_NVME_MACHO" | awk '{print $1}'))"
}

# --- Yardımcı: Güvenlik duvarı TCP 9999 kontrolü ---
check_firewall_netboot() {
    if command -v ufw >/dev/null 2>&1; then
        if sudo ufw status 2>/dev/null | grep -qi "Status: active"; then
            if ! sudo ufw status 2>/dev/null | grep -q "9999"; then
                warn "UFW güvenlik duvarı aktif ve TCP 9999 portu (Netboot) kapalı!"
                read -r -p "Geçici Netboot için TCP 9999 portunu açalım mı? (E/h): " fw_ans
                if [[ ! "$fw_ans" =~ ^[hHnN]$ ]]; then
                    sudo ufw allow 9999/tcp
                    ok "TCP 9999 portu açıldı."
                fi
            fi
        fi
    fi
}

# --- Yardımcı: Remote POSIX /bin/sh script çalıştır (SSH ControlMaster + gerçek PTY) ---
run_remote_script() {
    local ssh_user="$1"
    local remote_tmp="/tmp/iphone6s_nvme_step.sh"
    local local_tmp="${TMPDIR}/iphone6s_nvme_step.sh"
    cat > "$local_tmp"
    chmod +x "$local_tmp"

    local ssh_opts=(
        -o StrictHostKeyChecking=no
        -o UserKnownHostsFile=/dev/null
        -o LogLevel=ERROR
        -o ControlMaster=auto
        -o "ControlPath=${SSH_CTL}"
        -o ControlPersist=180
    )

    scp -q "${ssh_opts[@]}" "$local_tmp" "${ssh_user}@${PMOS_IP}:${remote_tmp}" </dev/tty
    ssh -tt "${ssh_opts[@]}" "${ssh_user}@${PMOS_IP}" "sh '${remote_tmp}'; rc=\$?; rm -f '${remote_tmp}'; exit \$rc" </dev/tty
    rm -f "$local_tmp"
}

# --- ADIM 4/5: Geçici Netboot Başlat + Otomatik iOS Sil & Dahili NVMe'ye Kur ---
step_flash_nvme_auto() {
    header "ADIM 4/5: Dahili NVMe SSD'ye Kalıcı Linux Kurulumu"

    local ssh_user
    ssh_user="$(detect_pmos_user)"

    # Telefon zaten Netboot ile açıksa (172.16.42.1 erişilebilirse) direkt devam et
    local started_bg_netboot=0
    if ping -c 1 -W 2 "$PMOS_IP" >/dev/null 2>&1 && (echo >/dev/tcp/"$PMOS_IP"/22) 2>/dev/null; then
        ok "Telefon zaten USB ağı üzerinde açık (${PMOS_IP}:22)!"
    else
        check_firewall_netboot
        local connected=0
        while [ "$connected" -eq 0 ]; do
            wait_for_dfu "ADIM 4/5: Kurulum Ortamını Başlatmak İçin DFU Moduna Alın (2/3)"

            info "Geçici kurulum çekirdeği (m1n1-linux.macho) gönderiliyor..."
            (
                cd "$REMOTE_BOOT_DIR"
                sudo env "PATH=$PATH" "TMPDIR=$TMPDIR" "PMOS_IPHONE_VARIANT=$IPHONE_VARIANT" \
                    ./remoteboot.sh boot "$OUT_NETBOOT_MACHO" "$OUT_STUB"
            )

            # Arka planda pmbootstrap netboot serve başlat (sudo önbelleğini tazele)
            sudo -v
            local netboot_log="${WORK_ROOT}/logs/netboot.log"
            info "Arka planda geçici Netboot sunucusu başlatılıyor (log: $netboot_log)..."
            "$PMB_BIN" netboot serve > "$netboot_log" 2>&1 &
            NETBOOT_PID=$!
            started_bg_netboot=1
            sleep 3

            if ! kill -0 "$NETBOOT_PID" 2>/dev/null; then
                err "Netboot sunucusu erken sonlandı! Son log satırları:"
                tail -n 20 "$netboot_log" || true
                NETBOOT_PID=""
                read -r -p "Tekrar denemek için Enter'a basın (İptal için Ctrl+C)..." _
                continue
            fi

            step_box "Telefon Açılıyor — Bekleyin..." \
                "• iPhone ekranında m1n1 logosu ve ardından Linux açılış yazıları akacak." \
                "• Sistem açıldığında USB üzerinden otomatik ağ (${CYAN}${PMOS_IP}${NC}) kurulacak." \
                "• Bu adım genelde ${BOLD}30–90 saniye${NC} sürer; USB kablosunu ÇIKARMAYIN."

            local elapsed=0
            local max_wait=180
            while [ "$elapsed" -lt "$max_wait" ]; do
                if ping -c 1 -W 1 "$PMOS_IP" >/dev/null 2>&1 && (echo >/dev/tcp/"$PMOS_IP"/22) 2>/dev/null; then
                    echo ""
                    ok "iPhone USB ağı ve SSH hazır! (${PMOS_IP}:22 — ${elapsed} sn)"
                    connected=1
                    break
                fi
                printf "\r  [BEKLENİYOR] iPhone USB ağı (${PMOS_IP}:22)... %3ds / %ds " "$elapsed" "$max_wait"
                sleep 2
                elapsed=$(( elapsed + 2 ))
            done

            if [ "$connected" -eq 0 ]; then
                echo ""
                warn "180 saniye içinde ${PMOS_IP}:22 yanıt vermedi."
                warn "Telefon ekranında Linux açıldıysa kablo/USB ağını kontrol edin; açılmadıysa DFU tekrar deneyin."
                read -r -p "Tekrar denemek için Enter'a, beklemeye devam için 'b' yazın: " retry_ans
                if [[ "$retry_ans" =~ ^[bB]$ ]]; then
                    while ! (ping -c 1 -W 1 "$PMOS_IP" >/dev/null 2>&1 && (echo >/dev/tcp/"$PMOS_IP"/22) 2>/dev/null); do
                        sleep 2
                    done
                    connected=1
                else
                    cleanup_runtime
                fi
            fi
        done
    fi

    # Telefona statik ARM64 sfdisk yedeğini gönder (internetsiz garantili bölümleme)
    info "Telefona SSH ile bağlanılıyor (${ssh_user}@${PMOS_IP}) — Adım 3'te belirlediğiniz şifreyi girin:"
    if [ -f "${ORCHARD_KDIR}/components/boot/sfdisk" ]; then
        scp -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
            -o ControlMaster=auto -o "ControlPath=${SSH_CTL}" -o ControlPersist=180 \
            "${ORCHARD_KDIR}/components/boot/sfdisk" "${ssh_user}@${PMOS_IP}:/tmp/sfdisk-static" </dev/tty || true
    fi

    # Mevcut NVMe diskini kontrol et ve göster
    run_remote_script "$ssh_user" <<'REMOTE_SHOW'
set -e
sudo modprobe nvme-apple
sleep 2
if [ ! -b /dev/nvme0n1 ]; then
    echo "HATA: /dev/nvme0n1 bulunamadi! Aktif kernel:"
    uname -r
    exit 1
fi
echo ""
echo "=== TESPİT EDİLEN DAHİLİ NVME DİSKİ (/dev/nvme0n1) ==="
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL /dev/nvme0n1 2>/dev/null || ls -la /dev/nvme0n1*
REMOTE_SHOW

    if [ "${INSTALL_MODE:-wipe}" = "wipe" ]; then
        echo ""
        echo -e "${RED}${BOLD}================================================================${NC}"
        echo -e "${RED}${BOLD}  SON ONAY — iOS SİLİNİP TÜM DİSK LİNUX YAPILACAK${NC}"
        echo -e "${RED}${BOLD}================================================================${NC}"
        echo "  • /dev/nvme0n1 üzerindeki iOS ve tüm kişisel veriler SİLİNECEKTİR!"
        echo "  • Apple syscfg / NVRAM / kalibrasyon alanlarına (nvme0n2+ ve NOR)"
        echo "    KESİNLİKLE DOKUNULMAZ — istediğiniz zaman DFU + iTunes/Finder ile"
        echo "    orijinal iOS'a geri dönebilirsiniz."
        echo "  • Tüm ~15 GB NVMe SSD tek parça Linux (LABEL=pmOS_root) olacaktır."
        echo ""
        read -r -p "Onaylıyorsanız büyük harfle IOS_SIL yazın: " confirm
        if [ "$confirm" != "IOS_SIL" ]; then
            warn "İşlem iptal edildi, telefonun diskine dokunulmadı."
            exit 0
        fi

        info "/dev/nvme0n1 sıfırlanıyor, ext4 (LABEL=pmOS_root) oluşturuluyor ve Linux kopyalanıyor..."
        run_remote_script "$ssh_user" <<'REMOTE_WIPE'
set -eu

sudo modprobe nvme-apple
sleep 1

if ! command -v sfdisk >/dev/null 2>&1 && [ -f /tmp/sfdisk-static ]; then
    chmod +x /tmp/sfdisk-static
    sudo mkdir -p /usr/local/bin
    sudo mv /tmp/sfdisk-static /usr/local/bin/sfdisk
    export PATH="/usr/local/bin:$PATH"
fi

NEED_PKGS=""
command -v sfdisk >/dev/null 2>&1 || NEED_PKGS="$NEED_PKGS sfdisk"
command -v mkfs.ext4 >/dev/null 2>&1 || NEED_PKGS="$NEED_PKGS e2fsprogs"
command -v rsync >/dev/null 2>&1 || NEED_PKGS="$NEED_PKGS rsync"
if [ -n "$NEED_PKGS" ]; then
    sudo apk add $NEED_PKGS || true
fi

for p in /dev/nvme0n1p*; do
    [ -b "$p" ] && sudo umount "$p" 2>/dev/null || true
done

echo "[BİLGİ] /dev/nvme0n1 üzerine temiz GPT + tek Linux bölümü yazılıyor..."
printf 'label: gpt\n,,L\n' | sudo sfdisk --wipe always --wipe-partitions always /dev/nvme0n1
sudo partprobe /dev/nvme0n1 2>/dev/null || sudo blockdev --rereadpt /dev/nvme0n1 2>/dev/null || true
sleep 2

TARGET_PART="/dev/nvme0n1p1"
if [ ! -b "$TARGET_PART" ]; then
    echo "HATA: $TARGET_PART oluşmadı!"
    ls -la /dev/nvme0n1*
    exit 1
fi

echo "[BİLGİ] $TARGET_PART ext4 (LABEL=pmOS_root) olarak biçimlendiriliyor..."
sudo mkfs.ext4 -F -L pmOS_root "$TARGET_PART"

sudo mkdir -p /mnt/pmos_nvme
sudo mount "$TARGET_PART" /mnt/pmos_nvme

echo "[BİLGİ] Linux sistemi dahili NVMe SSD'ye kopyalanıyor (1-3 dakika)..."
if command -v rsync >/dev/null 2>&1; then
    sudo rsync -aAXH --info=progress2 \
        --exclude='/dev/*' \
        --exclude='/proc/*' \
        --exclude='/sys/*' \
        --exclude='/tmp/*' \
        --exclude='/run/*' \
        --exclude='/mnt/*' \
        --exclude='/media/*' \
        --exclude='/lost+found' \
        / /mnt/pmos_nvme/
else
    for entry in /*; do
        base="$(basename "$entry")"
        case "$base" in
            dev|proc|sys|tmp|run|mnt|media|lost+found) continue ;;
        esac
        echo "  Kopyalanıyor: $entry"
        sudo cp -a "$entry" /mnt/pmos_nvme/
    done
fi

sudo mkdir -p /mnt/pmos_nvme/dev /mnt/pmos_nvme/proc /mnt/pmos_nvme/sys \
              /mnt/pmos_nvme/tmp /mnt/pmos_nvme/run /mnt/pmos_nvme/mnt /mnt/pmos_nvme/media
sudo chmod 1777 /mnt/pmos_nvme/tmp

sudo tee /mnt/pmos_nvme/etc/fstab >/dev/null <<'FSTAB'
LABEL=pmOS_root  /  ext4  defaults,noatime  0  1
FSTAB

sync
echo ""
echo "=== KURULUM SONRASI NVME DOLULUK ==="
df -h /mnt/pmos_nvme
sudo umount /mnt/pmos_nvme
echo "[TAMAM] Tüm /dev/nvme0n1 diski başarıyla Linux (pmOS_root) olarak kuruldu!"
REMOTE_WIPE
    else
        # Dual-Boot: iOS korunur, boş alana yeni GPT bölümü eklenir
        echo ""
        warn "Dual-Boot Modu: Mevcut iOS/APFS bölümlerine dokunulmaz, sadece ayrılmamış boş alana Linux kurulur."
        read -r -p "Devam etmek için büyük harfle EVET yazın: " confirm
        if [ "$confirm" != "EVET" ]; then
            warn "İşlem iptal edildi."
            exit 0
        fi

        run_remote_script "$ssh_user" <<'REMOTE_DUAL'
set -eu

sudo modprobe nvme-apple
sleep 1

if ! command -v sfdisk >/dev/null 2>&1 && [ -f /tmp/sfdisk-static ]; then
    chmod +x /tmp/sfdisk-static
    sudo mkdir -p /usr/local/bin
    sudo mv /tmp/sfdisk-static /usr/local/bin/sfdisk
    export PATH="/usr/local/bin:$PATH"
fi

NEED_PKGS=""
command -v sfdisk >/dev/null 2>&1 || NEED_PKGS="$NEED_PKGS sfdisk"
command -v mkfs.ext4 >/dev/null 2>&1 || NEED_PKGS="$NEED_PKGS e2fsprogs"
command -v rsync >/dev/null 2>&1 || NEED_PKGS="$NEED_PKGS rsync"
if [ -n "$NEED_PKGS" ]; then
    sudo apk add $NEED_PKGS || true
fi

TARGET_PART="$(sudo blkid 2>/dev/null | grep 'LABEL="pmOS_root"' | cut -d: -f1 | head -n1 || true)"
case "$TARGET_PART" in
    /dev/nvme0n1*)
        echo "[BİLGİ] Mevcut pmOS_root bölümü bulundu: $TARGET_PART (yeniden biçimlendirilecek)"
        ;;
    *)
        FREE_OUT="$(sudo sfdisk -F /dev/nvme0n1)"
        echo "$FREE_OUT"
        FREE_BYTES="$(printf '%s\n' "$FREE_OUT" | awk '/^[[:space:]]*[0-9]+/ {b=$4} END {print b}')"
        if [ -z "$FREE_BYTES" ]; then
            echo "HATA: Ayrılmamış boş alan bulunamadı! Önce Resize APFS ile alan açın."
            exit 1
        fi
        ls /dev/nvme0n1p* 2>/dev/null | sort > /tmp/parts_before || true
        printf ',+,L\n' | sudo sfdisk --append --no-reread /dev/nvme0n1 || printf ',+,L\n' | sudo sfdisk --append /dev/nvme0n1
        sudo partprobe /dev/nvme0n1 2>/dev/null || sudo blockdev --rereadpt /dev/nvme0n1 2>/dev/null || true
        sleep 2
        ls /dev/nvme0n1p* 2>/dev/null | sort > /tmp/parts_after || true
        TARGET_PART="$(grep -Fvx -f /tmp/parts_before /tmp/parts_after | tail -n1 || true)"
        rm -f /tmp/parts_before /tmp/parts_after
        if [ -z "$TARGET_PART" ] || [ ! -b "$TARGET_PART" ]; then
            echo "HATA: Yeni bölüm tespit edilemedi!"
            exit 1
        fi
        ;;
esac

sudo mkfs.ext4 -F -L pmOS_root "$TARGET_PART"
sudo mkdir -p /mnt/pmos_nvme
sudo mount "$TARGET_PART" /mnt/pmos_nvme

if command -v rsync >/dev/null 2>&1; then
    sudo rsync -aAXH --info=progress2 \
        --exclude='/dev/*' --exclude='/proc/*' --exclude='/sys/*' \
        --exclude='/tmp/*' --exclude='/run/*' --exclude='/mnt/*' \
        --exclude='/media/*' --exclude='/lost+found' \
        / /mnt/pmos_nvme/
else
    for entry in /*; do
        base="$(basename "$entry")"
        case "$base" in dev|proc|sys|tmp|run|mnt|media|lost+found) continue ;; esac
        sudo cp -a "$entry" /mnt/pmos_nvme/
    done
fi

sudo mkdir -p /mnt/pmos_nvme/dev /mnt/pmos_nvme/proc /mnt/pmos_nvme/sys \
              /mnt/pmos_nvme/tmp /mnt/pmos_nvme/run /mnt/pmos_nvme/mnt /mnt/pmos_nvme/media
sudo chmod 1777 /mnt/pmos_nvme/tmp
sudo tee /mnt/pmos_nvme/etc/fstab >/dev/null <<'FSTAB'
LABEL=pmOS_root  /  ext4  defaults,noatime  0  1
FSTAB

sync
df -h /mnt/pmos_nvme
sudo umount /mnt/pmos_nvme
echo "[TAMAM] Dual-Boot kurulumu tamamlandı ($TARGET_PART)!"
REMOTE_DUAL
    fi

    # Geçici Netboot ve SSH soketini kapat
    if [ "$started_bg_netboot" -eq 1 ]; then
        cleanup_runtime
    fi
    ok "Dahili NVMe SSD kurulumu başarıyla tamamlandı!"
}

# --- ADIM 5/5: Son DFU ve Kalıcı Kablosuz NVMe Boot ---
step_final_nvme_boot() {
    header "ADIM 5/5: Kurulum Tamamlandı — Kalıcı NVMe Linux Başlatılıyor!"

    wait_for_dfu "ADIM 5/5: Yeni Linux'unuzu Başlatmak İçin Son Kez DFU Moduna Alın (3/3)"

    info "m1n1-pmos-nvme.macho gönderiliyor..."
    (
        cd "$REMOTE_BOOT_DIR"
        sudo env "PATH=$PATH" "TMPDIR=$TMPDIR" "PMOS_IPHONE_VARIANT=$IPHONE_VARIANT" \
            ./remoteboot.sh boot "$OUT_NVME_MACHO" "$OUT_STUB"
    )

    echo ""
    echo -e "${GREEN}${BOLD}================================================================${NC}"
    echo -e "${GREEN}${BOLD}  TEBRİKLER! iPhone 6s Üzerinde Tam Native Linux Açılıyor!${NC}"
    echo -e "${GREEN}${BOLD}================================================================${NC}"
    step_box "Bundan Sonra Nasıl Kullanacaksınız?" \
        "1. ${GREEN}${BOLD}Telefon açılınca USB kablosunu çıkarabilirsiniz!${NC} Artık tamamen bağımsız çalışır." \
        "2. ${BOLD}Wi-Fi / Bluetooth / Dokunmatik / Ses:${NC} Orchard sürücüleri ve Apple firmware'leri gömülüdür." \
        "3. ${BOLD}Ekran Klavyesi (Plasma Desktop):${NC} Otomatik eklendi; görünmezse Ayarlar → Klavye → Sanal Klavye'den seçin." \
        "4. ${BOLD}Telefon kapanır veya yeniden başlarsa:${NC} Tekrar Linux'u açmak için sadece şunu çalıştırın:" \
        "      ${CYAN}${BOLD}bash boot.sh${NC}" \
        "5. ${BOLD}Orijinal iOS'a dönmek isterseniz:${NC} DFU moduna alıp iTunes / Finder ile geri yükleyebilirsiniz."
}

# --- Gelişmiş / Adım Adım Menü ---
show_expert_menu() {
    while true; do
        echo ""
        echo -e "${BOLD}${CYAN}================================================================${NC}"
        echo -e "${BOLD}${CYAN}  iPhone 6s Linux Kurulum Aracı — Gelişmiş Menü${NC}"
        echo -e "${BOLD}${CYAN}================================================================${NC}"
        echo "  Çalışma Alanı : $WORK_ROOT"
        echo "  Model / Board : iPhone ${IPHONE_VARIANT} ($(detect_board))"
        echo "  Kullanıcı/UI  : $(detect_pmos_user) / ${PMOS_UI:-plasma-desktop}"
        echo "----------------------------------------------------------------"
        echo "  1) Tam Otomatik Kurulum Sihirbazı (Adım 1 → 5)"
        echo "  2) Adım 1: Host Araçları & Orchard Bileşenlerini Kur"
        echo "  3) Adım 2: DFU Ön Hazırlık (remoteboot.sh prep)"
        echo "  4) Adım 3: postmarketOS Derle + Orchard Sürücüleri Entegre Et"
        echo "  5) Adım 4: Dahili NVMe'ye Kur (iOS Sil / Wipe)"
        echo "  6) Adım 4b: Dual-Boot — Resize APFS + Boş Alana Kur"
        echo "  7) Sadece NVMe Boot İmajını Yeniden Paketle (m1n1-pmos-nvme.macho)"
        echo "  8) Kurulu Linux'u Dahili NVMe'den Başlat (bash boot.sh)"
        echo "  9) Disk & Çalışma Alanı Durumu"
        echo " 10) Chroot Kapat & Çalışma Diskini Ayır (Unmount)"
        echo "  0) Çıkış"
        echo "----------------------------------------------------------------"
        read -r -p "Seçiminiz [0-10]: " ch
        case "$ch" in
            1)
                wizard_intro ""
                step_setup_tools
                step_prep_device
                step_build_and_integrate
                step_flash_nvme_auto
                step_final_nvme_boot
                ;;
            2) step_setup_tools ;;
            3) step_prep_device ;;
            4) step_build_and_integrate ;;
            5) INSTALL_MODE="wipe"; save_state; step_flash_nvme_auto ;;
            6) INSTALL_MODE="dualboot"; save_state; step_resize_apfs; step_flash_nvme_auto ;;
            7) pack_nvme_macho ;;
            8) exec bash "${REPO_DIR}/boot.sh" ;;
            9) show_workspace_status ;;
            10) unmount_workspace; exit 0 ;;
            0) exit 0 ;;
            *) warn "Geçersiz seçim: $ch" ;;
        esac
    done
}

# --- Giriş Noktası ---
case "${1:-}" in
    --help|-h)
        show_help
        exit 0
        ;;
    --boot)
        exec bash "${REPO_DIR}/boot.sh"
        ;;
    --status)
        init_workspace attach
        show_workspace_status
        exit 0
        ;;
    --unmount)
        init_workspace attach
        unmount_workspace
        exit 0
        ;;
    --menu)
        init_workspace full
        show_expert_menu
        exit 0
        ;;
    --dualboot)
        init_workspace full
        wizard_intro "dualboot"
        step_setup_tools
        step_prep_device
        step_build_and_integrate
        step_flash_nvme_auto
        step_final_nvme_boot
        ;;
    "")
        init_workspace full
        wizard_intro ""
        step_setup_tools
        step_prep_device
        step_build_and_integrate
        step_flash_nvme_auto
        step_final_nvme_boot
        ;;
    *)
        err "Bilinmeyen parametre: $1"
        show_help
        exit 1
        ;;
esac
