# 📱🐧 iPhone 6s / 6s Plus — Tam Native Linux Otomatik Kurulum Aracı

> 🇬🇧 **For English documentation:** [README.md](README.md)

[![Cihaz](https://img.shields.io/badge/Cihaz-iPhone%206s%20%2F%206s%20Plus%20(A9)-blue)](#desteklenen-cihazlar)
[![Kernel](https://img.shields.io/badge/Kernel-Orchard%207.3.0--rc1--apple--16k-brightgreen)](#neler-dahil)
[![Dağıtım](https://img.shields.io/badge/Sistem-postmarketOS%20(Alpine%20ARM64)-orange)](#neler-dahil)
[![Lisans](https://img.shields.io/badge/Lisans-MIT-lightgrey)](LICENSE)

Bu proje, **iPhone 6s veya iPhone 6s Plus (Apple A9 — S8000 Samsung ve S8003 TSMC)** cihazlarının dahili NVMe SSD'sine tek komutla **gerçek (bare-metal / native) Linux** kuran tam otomatik, adım adım rehberli bir kurulum aracıdır.

Sadece bilgisayara bağlı çalışan Netboot sistemlerinden farklı olarak, Linux'u doğrudan iPhone'un dahili NVMe diskine (`/dev/nvme0n1`) **Orchard Linux** donanım sürücüleri ve Apple firmware'leriyle birlikte kalıcı olarak kurar. Kurulum sonrası telefonu 5 saniyelik DFU komutuyla başlattıktan sonra **USB kablosunu çıkarıp tamamen bağımsız bir Linux bilgisayarı olarak kullanabilirsiniz!**

---

## ⚠️ Önemli Uyarılar (Başlamadan Önce Okuyun!)

1. **Veri Silinme Uyarısı:** Varsayılan kurulum modu **iOS'u ve `/dev/nvme0n1` üzerindeki tüm verileri silerek** tüm dahili SSD'yi (~15 GB) Linux'a ayırır.
   - Apple'ın fabrika kalibrasyon / NVRAM / `syscfg` bölümlerine (`nvme0n2+` ve NOR flash) **KESİNLİKLE dokunulmaz**. İstediğiniz zaman DFU + iTunes/Finder ile orijinal iOS'a geri dönebilirsiniz.
   - iOS'u silmeden yanına kurmak isterseniz `bash install.sh --dualboot` kullanabilirsiniz.
2. **Tethered Boot (Yeniden Başlatma):** Apple A7–A11 cihazlardaki tüm native Linux kurulumlarında olduğu gibi (`checkm8`), telefon tamamen kapanıp yeniden açıldığında bilgisayardan **5 saniyelik** `bash boot.sh` komutu gerekir. Açıldıktan sonra kabloyu çıkarabilirsiniz.
3. **Kablo Şartı:** Mutlaka **USB-A → Lightning** kablosu kullanın. USB-C → Lightning kabloları `checkm8` aşamasında hata verir.
4. **Live CD Kullanıcıları İçin Önemli Uyarı:** Eğer **Live CD / Live USB** kullanıyorsanız, programı çalıştırmadan **önce** mutlaka aşağıdaki komutu çalıştırarak `cdrom:` depolarını devre dışı bırakıp paket listesini güncelleyin:
   ```bash
   sudo sed -i '/cdrom:/s/^/#/' /etc/apt/sources.list /etc/apt/sources.list.d/*.list 2>/dev/null; sudo apt update
   ```
5. **Sorumluluk Reddi:** İşlem tamamen kendi sorumluluğunuzdadır. Başlamadan önce önemli verilerinizi yedekleyin.

---

## ✨ Neler Dahil?

- **Tam Otomatik Tek Komut Sihirbazı (`install.sh`):** Her adımda ne yapmanız gerektiğini Türkçe olarak ekranda gösterir.
- **Orchard `7.3.0-rc1-orchard-apple-16k` Çekirdeği + Apple Firmware'leri:** Dokunmatik (`apple_z2`), Wi-Fi (`brcmfmac`), Bluetooth, ses (ALSA UCM2), pil/şarj ve NVMe SSD sürücüleri otomatik olarak cihazınızın çipine (`n71` / `n71m` / `n66` / `n66m`) göre çıkarılıp sisteme gömülür.
- **Masaüstü Seçenekleri:**
  - **KDE Plasma Desktop** *(ekran klavyesi otomatik yapılandırılır — önerilen)*
  - **KDE Plasma Mobile** (telefon arayüzü)
  - **Phosh** (GNOME telefon arayüzü)
  - **XFCE4** *(çift DRM kartı için Xorg `99-apple-adbe.conf` yaması otomatik eklenir)*
  - **Console** (sadece terminal)
- **Live CD Dostu (Linux Mint / Ubuntu Live USB):** Klasör NTFS veya exFAT (Windows diski / USB bellek) üzerindeyse, Live CD RAM'ini (`/`) doldurmamak için klasör içinde otomatik sparse `pmos_ext4.img` konteyneri oluşturur ve tüm önbellekleri orada tutar.
- **Ubuntu 24.04 / Linux Mint 22 Uyumlu:** `irecovery 1.0.0` eksik `MODEL`/`PRODUCT` hatasını otomatik yamalar.

---

## 📱 Desteklenen Cihazlar ve Donanım Durumu

| Cihaz | İşlemci (SoC) | Board Kodları | Durum |
|---|---|---|---|
| **iPhone 6s** (`iPhone8,1`) | Apple A9 Samsung (`S8000`) | `n71` (`n71ap`) | ✅ Test Edildi |
| **iPhone 6s** (`iPhone8,1`) | Apple A9 TSMC (`S8003`) | `n71m` (`n71map`) | ✅ Test Edildi |
| **iPhone 6s Plus** (`iPhone8,2`) | Apple A9 Samsung (`S8000`) | `n66` (`n66ap`) | ✅ Destekleniyor |
| **iPhone 6s Plus** (`iPhone8,2`) | Apple A9 TSMC (`S8003`) | `n66m` (`n66map`) | ✅ Destekleniyor |

### Çalışan Donanımlar
- ✅ Ekran (`apple-adbe`) ve Dokunmatik (`apple_z2`)
- ✅ Wi-Fi (`brcmfmac`) ve Bluetooth
- ✅ Dahili NVMe SSD (`nvme-apple`) — kalıcı depolama, açıldıktan sonra kablosuz kullanım
- ✅ Pil / Şarj ve Ses (ALSA UCM2)
- ✅ USB Ağı (`172.16.42.1`) ve SSH erişimi
- ⚠️ Hücresel Hat (SIM/Baseband) ve Kameralar henüz desteklenmez

---

## 💻 Gereksinimler (Bilgisayar)

- **Linux (veya Live USB):** Linux Mint 21/22, Ubuntu 22.04/24.04, Debian 12+ (`x86_64`)
  - *Live CD kullanıyorsanız:* Bu klasörü en az **12 GB boş alanı** olan bir diske (Windows NTFS, exFAT veya ext4) koyun. **FAT32 kullanmayın** (4 GB dosya sınırı vardır).
- **İnternet bağlantısı** (yaklaşık 15–25 dakika sürer)
- **USB-A → Lightning kablosu**

---

## 🚀 Kurulum Adımları

### 1. İndirin ve Klasöre Girin
`.zip` dosyasını dışarı çıkarın (veya `git clone` ile indirin) ve klasörün içinde terminal açın:

```bash
cd iphone6s-linux-installer
```

### 2. Otomatik Kurulumu Başlatın
> ⚠️ **`sudo` İLE ÇALIŞTIRMAYIN!** Normal kullanıcı ile başlatın; gerektiğinde kendisi şifre soracaktır.

```bash
bash install.sh
```

Script sizi 5 adımda yönlendirecektir:
1. **Araç Kurulumu:** `pmbootstrap`, `ipsw`, `remote_boot` ve Orchard sürücülerini bu klasöre kurar.
2. **DFU Ön Hazırlık (1/3):** Telefonu DFU moduna almanızı ister, çipi (`S8000`/`S8003`) algılar ve Apple boot dosyalarını hazırlar.
3. **Linux İmajı Derleme:** Seçtiğiniz masaüstü ile postmarketOS'u derler, Apple firmware'lerini çıkarır ve hem geçici Netboot hem kalıcı NVMe boot imajlarını paketler.
4. **Otomatik NVMe Kurulumu (2/3):** Geçici Netboot'u arka planda açar, telefonun USB ağı (`172.16.42.1`) gelince son onayınızı (`IOS_SIL`) alır, `/dev/nvme0n1` üzerindeki iOS'u silip tüm Linux sistemini dahili SSD'ye kopyalar.
5. **Kalıcı Kablosuz Açılış (3/3):** Son kez DFU moduna alıp telefonu doğrudan dahili NVMe SSD'den başlatır. Masaüstü gelince USB kablosunu çıkarabilirsiniz!

### 3. Daha Sonra Telefonu Yeniden Başlatmak (~5 Saniye)
Telefon kapandığında veya yeniden başladığında DFU moduna alıp sadece şunu çalıştırın:

```bash
bash boot.sh
```
Masaüstü açılınca USB kablosunu çıkarın!

---

## 🎮 iPhone 6s'i DFU Moduna Alma

1. Telefonu **USB-A → Lightning** kablosuyla bilgisayara bağlayın.
2. **Güç (Power) + Home** tuşlarına aynı anda tam **8 saniye** basılı tutun (ekran kararır).
3. 8. saniyede **Güç tuşunu bırakın**, ama **Home tuşunu 10 saniye daha** basılı tutun.
4. Ekran **TAMAMEN SİYAH** kalmalıdır. *(Apple logosu veya kablo işareti çıkarsa 2. adımdan tekrar deneyin.)*

---

## 🛠️ Diğer Komutlar

```bash
bash install.sh             # Tam otomatik kurulum (Varsayılan: iOS Sil → Sadece Linux)
bash install.sh --dualboot  # Dual-Boot kurulumu (iOS korunur, Resize APFS kullanılır)
bash install.sh --menu      # Gelişmiş / adım adım menü
bash install.sh --status    # Disk kullanımı ve çalışma alanı durumu
bash install.sh --unmount   # Chroot'ları kapat ve pmos_ext4.img bağlantısını ayır

bash boot.sh                # Kurulu Linux'u dahili NVMe'den başlat (5 sn)
bash boot.sh --netboot      # Geçici USB Netboot kurtarma ortamında başlat
```

---

## ❓ Sık Sorulan Sorular & Sorun Giderme

- **KDE Plasma Desktop'ta ekran klavyesi açılmıyorsa:**
  **Sistem Ayarları → Klavye → Sanal Klavye (Virtual Keyboard)** menüsünden `Plasma Keyboard` veya `Maliit` seçip **Uygula** deyin. Paket yüklü değilse terminalden kurabilirsiniz:
  ```bash
  sudo apk add plasma-keyboard   # veya: sudo apk add maliit-keyboard
  ```
- **DFU / checkm8 aşaması takılıyorsa:**
  USB-C adaptör/hub kullanmayın; **USB-A → Lightning** kablosunu doğrudan bilgisayarın USB-A portuna takın.
- **Orijinal iOS'a nasıl geri dönerim?**
  Telefonu DFU moduna alıp Windows'ta **iTunes** veya Mac'te **Finder** ile "iPhone'a Geri Yükle (Restore)" yapmanız yeterlidir. Apple'ın `syscfg`/NVRAM alanları korunduğu için sorunsuz geri yüklenir.

---

## 🙏 Teşekkür ve Kaynak Projeler

- **[Orchard Linux](https://orchardlinux.org/)** (`7.3.0-rc1-orchard-apple-16k` çekirdeği, `m1n1`, `orchard` CLI ve Apple firmware reçeteleri)
- **[postmarketOS](https://postmarketos.org/)** (`pmbootstrap` ve Alpine ARM64 ekosistemi)
- **[HoolockLinux](https://github.com/HoolockLinux/remote_boot)** (`remote_boot` ve `gaster`)
- **[Asahi Linux `m1n1`](https://github.com/AsahiLinux/m1n1)**, **[blacktop/ipsw](https://github.com/blacktop/ipsw)** ve **`checkm8`**
