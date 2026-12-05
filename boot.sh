#!/usr/bin/env bash
# ==============================================================================
# iphone6s-linux-installer — Hızlı Tethered Boot Başlatıcı (boot.sh)
# ==============================================================================
# Kurulum tamamlandıktan sonra iPhone 6s / 6s Plus'ınız yeniden başladığında
# dahili NVMe SSD'deki Linux'u 5 saniyede açmak için bu scripti çalıştırın.
#
# Kullanım:
#   bash boot.sh            # Dahili NVMe SSD'den Linux'u aç (açılınca kabloyu çıkar!)
#   bash boot.sh --netboot  # Kurtarma / USB Netboot modunda aç
# ==============================================================================

set -Eeuo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib_common.sh
source "${REPO_DIR}/scripts/lib_common.sh"

require_non_root
init_workspace attach

if [ ! -x "${REMOTE_BOOT_DIR}/remoteboot.sh" ]; then
    err "remote_boot bulunamadı! Önce 'bash install.sh' ile kurulum yapın."
    exit 1
fi

if [ "${1:-}" = "--netboot" ]; then
    header "iPhone 6s — USB Netboot Kurtarma Modu"
    if [ ! -f "$OUT_NETBOOT_MACHO" ] || [ ! -f "$OUT_STUB" ]; then
        err "Netboot imajı bulunamadı: $OUT_NETBOOT_MACHO"
        exit 1
    fi
    wait_for_dfu "Netboot Kurtarma Modu İçin DFU Gerekli"
    info "Netboot imajı gönderiliyor..."
    (
        cd "$REMOTE_BOOT_DIR"
        sudo env "PATH=$PATH" "TMPDIR=$TMPDIR" "PMOS_IPHONE_VARIANT=$IPHONE_VARIANT" \
            ./remoteboot.sh boot "$OUT_NETBOOT_MACHO" "$OUT_STUB"
    )
    ok "Payload gönderildi! Netboot sunucusu başlatılıyor (Durdurmak için Ctrl+C)..."
    exec "$PMB_BIN" netboot serve
fi

header "iPhone 6s / 6s Plus — Dahili NVMe Linux Başlatıcı"

if [ ! -f "$OUT_NVME_MACHO" ] || [ ! -f "$OUT_STUB" ]; then
    err "NVMe boot imajı henüz oluşturulmamış: $OUT_NVME_MACHO"
    err "Önce 'bash install.sh' ile kurulumu tamamlayın."
    exit 1
fi

echo -e "  ${BOLD}Model       :${NC} iPhone ${IPHONE_VARIANT} (Board: $(detect_board))"
echo -e "  ${BOLD}Boot İmajı  :${NC} $OUT_NVME_MACHO ($(du -h "$OUT_NVME_MACHO" | awk '{print $1}'))"

wait_for_dfu "Linux'u Başlatmak İçin iPhone'u DFU Moduna Alın"

info "m1n1-pmos-nvme.macho iPhone'a gönderiliyor (checkm8 + m1n1)..."
(
    cd "$REMOTE_BOOT_DIR"
    sudo env "PATH=$PATH" "TMPDIR=$TMPDIR" "PMOS_IPHONE_VARIANT=$IPHONE_VARIANT" \
        ./remoteboot.sh boot "$OUT_NVME_MACHO" "$OUT_STUB"
)

echo ""
ok "BAŞARILI! Linux iPhone'un dahili NVMe SSD'sinden açılıyor!"
step_box "Şimdi Ne Yapmalısınız?" \
    "• ${GREEN}${BOLD}Telefon açılınca USB kablosunu çıkarabilirsiniz!${NC} (Artık bilgisayara bağlı kalması gerekmez.)" \
    "• Tüm uygulamalarınız, dosyalarınız ve Wi-Fi/sistem ayarlarınız dahili SSD'ye kalıcı kaydedilir." \
    "• USB üzerinden SSH bağlanmak isterseniz: ${CYAN}ssh $(detect_pmos_user)@${PMOS_IP}${NC}" \
    "• Telefon kapanıp yeniden açıldığında tekrar Linux'a girmek için sadece ${GREEN}bash boot.sh${NC} çalıştırın."
