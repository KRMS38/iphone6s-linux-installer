# 📱🐧 iPhone 6s / 6s Plus Native Linux Installer

> 🇹🇷 **Türkçe kurulum rehberi için:** [README_TR.md](README_TR.md)

[![Device](https://img.shields.io/badge/Device-iPhone%206s%20%2F%206s%20Plus%20(A9)-blue)](#supported-devices)
[![Kernel](https://img.shields.io/badge/Kernel-Orchard%207.3.0--rc1--apple--16k-brightgreen)](#whats-included)
[![OS](https://img.shields.io/badge/Distro-postmarketOS%20(Alpine%20ARM64)-orange)](#whats-included)
[![License](https://img.shields.io/badge/License-MIT-lightgrey)](LICENSE)

An automated, interactive, single-command installer that installs **full bare-metal native Linux** onto the internal NVMe SSD of an **iPhone 6s or iPhone 6s Plus (Apple A9 — S8000 Samsung & S8003 TSMC)**.

Unlike RAM-only Netboot setups, this installer flashes Linux permanently onto the internal NVMe SSD (`/dev/nvme0n1`) with full **Orchard Linux** hardware drivers and Apple peripheral firmware, then boots it via a custom BusyBox NVMe initramfs (`m1n1-pmos-nvme.macho`) — **so once booted, you can unplug the USB cable and use your iPhone as a standalone Linux computer!**

---

## ⚠️ Important Warnings (Read First!)

1. **Data Loss Warning:** The default installation mode **wipes iOS and all personal data on `/dev/nvme0n1`** to dedicate the entire internal SSD (~15 GB on 16 GB models) to Linux.
   - Apple's factory calibration / NVRAM / `syscfg` namespaces (`nvme0n2+` and NOR flash) are **never touched**, so you can always restore stock iOS via DFU mode + iTunes / Finder at any time.
   - Prefer keeping iOS? Run `bash install.sh --dualboot` (uses Orchard Resize APFS).
2. **Tethered Boot:** Like all native Linux installs on Apple A7–A11 devices (`checkm8`), the phone requires a quick **5-second USB boot (`bash boot.sh`)** whenever it powers off or reboots. Once booted into Linux, unplug the USB cable freely.
3. **USB Cable Requirement:** You **MUST** use a **USB-A → Lightning** cable. USB-C → Lightning cables fail with the `checkm8` BootROM exploit.
4. **Live CD Users (APT Fix):** If you are running from a **Live CD / Live USB**, you **MUST** disable the `cdrom:` APT repository entries and refresh package lists **before** running the installer:
   ```bash
   sudo sed -i '/cdrom:/s/^/#/' /etc/apt/sources.list /etc/apt/sources.list.d/*.list 2>/dev/null; sudo apt update
   ```
5. **Disclaimer:** Use at your own risk. Always back up your iPhone before starting.

---

## ✨ What's Included

| Component | Details |
|---|---|
| **Base OS** | [postmarketOS](https://postmarketos.org/) (`apple-idevice`, ARM64 16K page size) |
| **Desktop Choices** | KDE Plasma Desktop *(with auto-configured on-screen keyboard)*, Plasma Mobile, Phosh, XFCE4 *(with dual-DRM Xorg fix)*, or Console |
| **Linux Kernel** | [Orchard Linux](https://orchardlinux.org/) `7.3.0-rc1-orchard-apple-16k` + Orchard `m1n1-idevice.macho` |
| **Hardware Firmware** | Auto-extracted per-board via `orchard fw build --type peripheral` (Touchscreen `apple_z2`, Wi-Fi `brcmfmac`, Bluetooth, Audio/UCM2, SmartIO, AOP, Battery, GPU) |
| **Storage Boot** | Custom static ARM64 BusyBox NVMe initramfs (`nvme-apple.ko` + dependencies → mounts `LABEL=pmOS_root`) |
| **Live CD Friendly** | Works seamlessly on **Linux Mint / Ubuntu Live CD**! Automatically creates a sparse ext4 container (`pmos_ext4.img`) when run from NTFS/exFAT so Live CD RAM (`/`) never fills up |
| **Ubuntu 24.04 / Mint 22 Fix** | Automatically patches `HoolockLinux/remote_boot` for `irecovery 1.0.0` (`CPID → MODEL/PRODUCT`) |

---

## 📱 Supported Devices & Hardware Status

| Device | SoC | Board IDs | Status |
|---|---|---|---|
| **iPhone 6s** (`iPhone8,1`) | Apple A9 Samsung (`S8000`) | `n71` (`n71ap`) | ✅ Tested & Supported |
| **iPhone 6s** (`iPhone8,1`) | Apple A9 TSMC (`S8003`) | `n71m` (`n71map`) | ✅ Tested & Supported |
| **iPhone 6s Plus** (`iPhone8,2`) | Apple A9 Samsung (`S8000`) | `n66` (`n66ap`) | ✅ Supported |
| **iPhone 6s Plus** (`iPhone8,2`) | Apple A9 TSMC (`S8003`) | `n66m` (`n66map`) | ✅ Supported |

### Hardware Features
- ✅ **Display (`apple-adbe`)** & **Touchscreen (`apple_z2`)**
- ✅ **Wi-Fi (`brcmfmac` BCM4350)** & **Bluetooth**
- ✅ **Internal NVMe SSD (`nvme-apple`)** — persistent storage, cable-free after boot
- ✅ **USB Gadget Networking (`172.16.42.1`)** & SSH
- ✅ **Battery / Charging & Audio (ALSA UCM2)**
- ⚠️ **Cellular / Baseband & Cameras:** Not supported on mainline Linux

---

## 💻 Requirements (Host PC)

- **Linux PC or Live USB:** Ubuntu 22.04/24.04, Linux Mint 21/22, Debian 12+, or Pop!_OS (`x86_64`)
  - *Using a Live CD?* Put this folder on a Windows partition (NTFS) or external drive (exFAT/ext4) with **at least 12 GB free space** (not FAT32, which has a 4 GB file limit).
- **Internet connection** (downloads toolchain, Alpine/postmarketOS packages, Orchard kernel & ~30 MB Apple firmware slices)
- **USB-A → Lightning cable**

---

## 🚀 Quick Start

### 1. Download & Extract
```bash
git clone https://github.com/KRMS38/iphone6s-linux-installer.git
cd iphone6s-linux-installer
```
*(Or extract `iphone6s-linux-installer.zip` and open a terminal inside the folder.)*

### 2. Run the Automatic Installer
> Do **NOT** run with `sudo` — run as your regular user; the script will ask for `sudo` automatically when needed.

```bash
bash install.sh
```

The interactive wizard will guide you step-by-step through all 5 stages (~15–25 minutes total):
1. **Host Toolchain Setup** — installs dependencies, `pmbootstrap`, `ipsw`, `remote_boot`, and Orchard components inside this folder.
2. **DFU Prep (1/3)** — detects your exact A9 chip (`S8000` vs `S8003`) and prepares `iBSS`/`iBEC`.
3. **OS Build & Driver Integration** — builds postmarketOS with your chosen desktop UI, extracts Apple peripheral firmware, integrates Orchard drivers, and packs both Netboot and NVMe boot images.
4. **Automated NVMe Flash (2/3)** — boots the temporary Netboot installer in the background, waits for the iPhone over USB (`172.16.42.1`), asks for final confirmation (`IOS_SIL`), wipes `/dev/nvme0n1`, formats `LABEL=pmOS_root`, and copies the full OS to the internal SSD.
5. **Final Cable-Free Boot (3/3)** — boots directly from internal NVMe SSD (`m1n1-pmos-nvme.macho`). Unplug USB once the desktop appears!

### 3. Booting Again Later (Takes ~5 Seconds)
Whenever your iPhone shuts down or restarts, put it into DFU mode and run:
```bash
bash boot.sh
```
Once the desktop loads, unplug the USB cable!

---

## 🎮 How to Enter DFU Mode (iPhone 6s / 6s Plus)

1. Connect the iPhone using a **USB-A → Lightning** cable.
2. Press and hold **Power + Home** together for **8 seconds** (screen turns black).
3. At 8 seconds, **release Power**, but **keep holding Home for 10 more seconds**.
4. The screen must stay **completely black**. *(If the Apple logo or recovery screen appears, repeat from step 2.)*

---

## 🛠️ Extra Commands & Options

```bash
bash install.sh             # Full automated wizard (default: Wipe iOS -> Full Linux)
bash install.sh --dualboot  # Dual-Boot mode (keeps iOS using Orchard Resize APFS)
bash install.sh --menu      # Expert step-by-step menu
bash install.sh --status    # Check workspace & disk usage
bash install.sh --unmount   # Cleanly shut down chroots & unmount pmos_ext4.img

bash boot.sh                # Quick tethered boot into internal NVMe Linux
bash boot.sh --netboot      # Boot temporary USB Netboot rescue environment
```

---

## ❓ Troubleshooting

- **On-screen keyboard does not pop up in KDE Plasma Desktop:**
  Open **System Settings → Keyboard → Virtual Keyboard**, select `Plasma Keyboard` or `Maliit`, and click **Apply**. If missing, install via terminal:
  ```bash
  sudo apk add plasma-keyboard   # or: sudo apk add maliit-keyboard
  ```
- **`checkm8` fails or hangs in DFU:**
  Switch to a **USB-A → Lightning** cable and plug directly into a motherboard USB-A port (avoid USB-C hubs/adapters).
- **How do I restore stock iOS later?**
  Put the iPhone into DFU mode, connect to iTunes (Windows) or Finder (macOS), and click **Restore iPhone**. Because `nvme0n2+` (`syscfg`/NVRAM) is never modified, stock iOS restores cleanly.

---

## 🙏 Credits & Upstream Projects

This installer glues together and automates incredible work from the Apple Linux community:
- **[Orchard Linux](https://orchardlinux.org/) / [OrchardLinux](https://github.com/OrchardLinux)** — `7.3.0-rc1-orchard-apple-16k` kernel, `m1n1`, `orchard` CLI, peripheral firmware extraction & Resize APFS
- **[postmarketOS](https://postmarketos.org/)** — `pmbootstrap` & Alpine ARM64 mobile/desktop rootfs
- **[HoolockLinux](https://github.com/HoolockLinux/remote_boot)** — `remote_boot`, `gaster`, and `m1n1` A7–A11 bring-up
- **[Asahi Linux `m1n1`](https://github.com/AsahiLinux/m1n1)** & **[blacktop/ipsw](https://github.com/blacktop/ipsw)**
- **`checkm8` BootROM exploit** by axi0mX
