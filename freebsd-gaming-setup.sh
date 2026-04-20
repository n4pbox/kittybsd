#!/bin/sh
# ==============================================================================
#  FreeBSD Gaming Setup Script
#  Instala: KDE Plasma, drivers GPU (NVIDIA/AMD/VMware/Intel),
#           Wine-Proton, DXVK, Steam via Wine-Proton (steam-bottler)
#
#  Uso (como root):
#    fetch https://raw.githubusercontent.com/SEU_REPO/main/freebsd-gaming-setup.sh
#    sh freebsd-gaming-setup.sh
#
#  Requisitos: FreeBSD 14.x ou 15.x, root, internet
# ==============================================================================

# Cores
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
RESET='\033[0m'

msg()    { printf "${GREEN}[OK]${RESET} %s\n" "$1"; }
info()   { printf "${BLUE}[INFO]${RESET} %s\n" "$1"; }
warn()   { printf "${YELLOW}[AVISO]${RESET} %s\n" "$1"; }
err()    { printf "${RED}[ERRO]${RESET} %s\n" "$1"; exit 1; }
header() { printf "\n${BOLD}${CYAN}==> %s${RESET}\n" "$1"; }
ask()    { printf "${YELLOW}[?]${RESET} %s " "$1"; }

# ------------------------------------------------------------------------------
check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        err "Execute como root: su - ou sudo sh $0"
    fi
}

check_freebsd() {
    if [ "$(uname -s)" != "FreeBSD" ]; then
        err "Este script e exclusivo para FreeBSD."
    fi
    FREEBSD_VER=$(uname -r | cut -d. -f1)
    info "FreeBSD versao principal: $FREEBSD_VER"
    if [ "$FREEBSD_VER" -lt 14 ]; then
        warn "Versao abaixo de 14. Recomendado: FreeBSD 14.3+ ou 15.0+"
    fi
}

detect_user() {
    MAIN_USER=""
    for u in $(ls /home 2>/dev/null); do
        MAIN_USER="$u"
        break
    done
    if [ -z "$MAIN_USER" ]; then
        ask "Nome do usuario desktop (nao-root):"
        read MAIN_USER
    fi
    if ! id "$MAIN_USER" >/dev/null 2>&1; then
        err "Usuario '$MAIN_USER' nao encontrado."
    fi
    info "Usuario desktop: $MAIN_USER"
}

# ------------------------------------------------------------------------------
detect_gpu() {
    header "Deteccao de GPU"
    GPU_INFO=$(pciconf -lv 2>/dev/null | grep -A4 "display" || true)
    GPU_TYPE="unknown"

    if echo "$GPU_INFO" | grep -qi "NVIDIA"; then
        GPU_TYPE="nvidia"
        info "GPU NVIDIA detectada."
    elif echo "$GPU_INFO" | grep -qi "AMD\|ATI\|Radeon"; then
        GPU_TYPE="amd"
        info "GPU AMD/ATI detectada."
    elif echo "$GPU_INFO" | grep -qi "Intel"; then
        GPU_TYPE="intel"
        info "GPU Intel detectada."
    elif echo "$GPU_INFO" | grep -qi "VMware\|VirtualBox\|QEMU\|Bochs"; then
        GPU_TYPE="vmware"
        info "Ambiente virtual detectado."
    else
        if dmesg 2>/dev/null | grep -qi "vmware\|virtualbox\|qemu\|bhyve"; then
            GPU_TYPE="vmware"
            info "Hypervisor detectado via dmesg."
        else
            warn "GPU nao identificada automaticamente."
        fi
    fi
}

choose_driver() {
    header "Selecao de Driver de GPU"
    printf "\nGPU detectada: %s\n\n" "$GPU_TYPE"
    printf "  1) NVIDIA        (nvidia-driver + kmod)\n"
    printf "  2) AMD / ATI     (drm-kmod + xf86-video-amdgpu)\n"
    printf "  3) Intel         (drm-kmod + xf86-video-intel)\n"
    printf "  4) VMware Guest  (open-vm-tools + xf86-video-vmware)\n"
    printf "  5) VirtualBox Guest (virtualbox-ose-additions)\n"
    printf "  6) VESA/SCFB     (driver generico)\n"
    printf "  7) Pular\n\n"

    case "$GPU_TYPE" in
        nvidia) SUGGESTED=1 ;;
        amd)    SUGGESTED=2 ;;
        intel)  SUGGESTED=3 ;;
        vmware) SUGGESTED=4 ;;
        *)      SUGGESTED=6 ;;
    esac

    ask "Opcao [sugerido: $SUGGESTED]:"
    read DRIVER_CHOICE
    [ -z "$DRIVER_CHOICE" ] && DRIVER_CHOICE="$SUGGESTED"
}

# ------------------------------------------------------------------------------
install_driver_nvidia() {
    header "Instalando driver NVIDIA"

    info "Configurando repositorio latest para pacotes NVIDIA consistentes..."
    mkdir -p /usr/local/etc/pkg/repos
    printf 'FreeBSD: {\n  url: "pkg+https://pkg.FreeBSD.org/${ABI}/latest",\n  mirror_type: "srv",\n  signature_type: "fingerprints",\n  fingerprints: "/usr/share/keys/pkg",\n  enabled: yes\n}\n' \
        > /usr/local/etc/pkg/repos/FreeBSD.conf
    pkg update -f

    pkg install -y nvidia-driver nvidia-drm-kmod nvidia-settings nvidia-xconfig linux-nvidia-libs

    sysrc kld_list+="nvidia-modeset"
    sysrc linux_enable="YES"

    mkdir -p /usr/local/etc/X11/xorg.conf.d
    printf 'Section "Device"\n    Identifier "NVIDIA Card"\n    Driver     "nvidia"\nEndSection\n' \
        > /usr/local/etc/X11/xorg.conf.d/10-nvidia.conf

    kldload linux 2>/dev/null || true
    kldload linux64 2>/dev/null || true

    msg "Driver NVIDIA instalado. Reinicie para ativar o modulo do kernel."
}

install_driver_amd() {
    header "Instalando driver AMD/ATI"
    pkg install -y drm-kmod xf86-video-amdgpu mesa-dri mesa-libs vulkan-loader
    sysrc kld_list+="amdgpu"
    pw groupmod video -m "$MAIN_USER" 2>/dev/null || true
    msg "Driver AMD instalado."
}

install_driver_intel() {
    header "Instalando driver Intel"
    pkg install -y drm-kmod xf86-video-intel mesa-dri mesa-libs
    sysrc kld_list+="i915kms"
    pw groupmod video -m "$MAIN_USER" 2>/dev/null || true
    msg "Driver Intel instalado."
}

install_driver_vmware() {
    header "Instalando drivers VMware Guest"
    pkg install -y open-vm-tools xf86-video-vmware xf86-input-vmmouse
    sysrc vmware_guest_vmblock_enable="YES"
    sysrc vmware_guest_vmmemctl_enable="YES"
    sysrc vmware_guestd_enable="YES"

    mkdir -p /usr/local/etc/X11/xorg.conf.d
    printf 'Section "Device"\n    Identifier "VMware SVGA"\n    Driver     "vmware"\nEndSection\nSection "InputDevice"\n    Identifier "VMware Mouse"\n    Driver     "vmmouse"\nEndSection\n' \
        > /usr/local/etc/X11/xorg.conf.d/10-vmware.conf

    msg "Drivers VMware instalados."
}

install_driver_virtualbox() {
    header "Instalando VirtualBox Guest Additions"
    pkg install -y virtualbox-ose-additions
    sysrc vboxguest_enable="YES"
    sysrc vboxservice_enable="YES"
    pw groupmod vboxusers -m "$MAIN_USER" 2>/dev/null || true
    msg "VirtualBox Guest Additions instalados."
}

install_driver_vesa() {
    header "Instalando driver VESA/SCFB"
    pkg install -y xf86-video-vesa xf86-video-scfb mesa-dri
    msg "Driver VESA/SCFB instalado."
}

install_gpu_driver() {
    case "$DRIVER_CHOICE" in
        1) install_driver_nvidia ;;
        2) install_driver_amd ;;
        3) install_driver_intel ;;
        4) install_driver_vmware ;;
        5) install_driver_virtualbox ;;
        6) install_driver_vesa ;;
        7) info "Driver pulado." ;;
        *) warn "Opcao invalida, pulando driver." ;;
    esac
}

# ------------------------------------------------------------------------------
install_kde() {
    header "Instalando KDE Plasma 6 + Xorg + SDDM"

    pkg install -y \
        xorg \
        kde \
        plasma6-sddm-kcm \
        sddm \
        pipewire \
        wireplumber \
        dbus \
        konsole \
        dolphin \
        ark \
        gwenview \
        kate \
        firefox \
        plasma6-plasma

    sysrc dbus_enable="YES"
    sysrc sddm_enable="YES"

    mkdir -p /usr/local/etc/polkit-1/rules.d
    printf 'polkit.addRule(function(action, subject) {\n    if (subject.isInGroup("operator")) {\n        return polkit.Result.YES;\n    }\n});\n' \
        > /usr/local/etc/polkit-1/rules.d/40-wheel-group.rules

    pw groupmod operator -m "$MAIN_USER" 2>/dev/null || true
    pw groupmod video -m "$MAIN_USER" 2>/dev/null || true
    pw groupmod wheel -m "$MAIN_USER" 2>/dev/null || true

    msg "KDE Plasma instalado."
}

# ------------------------------------------------------------------------------
install_wine_proton() {
    header "Instalando Wine-Proton + DXVK + Vulkan"

    pkg install -y \
        wine-proton \
        winetricks \
        vulkan-loader \
        vulkan-tools \
        mesa-vulkan-layers \
        libGL \
        mesa-dri \
        mesa-libs

    pkg install -y dxvk 2>/dev/null || warn "DXVK nao encontrado via pkg."
    pkg install -y vkd3d-proton 2>/dev/null || warn "vkd3d-proton nao disponivel."

    msg "Wine-Proton instalado."
    info "Para usar: WINEPREFIX=~/.wine-proton /usr/local/wine-proton/bin/wine <programa>"
}

# ------------------------------------------------------------------------------
install_steam_bottler() {
    header "Instalando Steam via steam-bottler (Wine-Proton, sem Linuxulator)"

    STEAM_PKG_URL="https://github.com/es-j3/steam-bottler/releases/download/1.0.8/steam-bottler-1.0.8.pkg"
    STEAM_PKG_TMP="/tmp/steam-bottler.pkg"

    info "Baixando steam-bottler..."
    if fetch -o "$STEAM_PKG_TMP" "$STEAM_PKG_URL" 2>/dev/null; then
        pkg install -y "$STEAM_PKG_TMP" || pkg add "$STEAM_PKG_TMP"
        rm -f "$STEAM_PKG_TMP"
        info "Execute como $MAIN_USER para instalar o Steam: steam-bottler install"
        msg "steam-bottler instalado. Para iniciar: steam-bottler"
    else
        warn "Download falhou. Instale manualmente:"
        warn "  fetch $STEAM_PKG_URL"
        warn "  pkg install steam-bottler-1.0.8.pkg"
    fi
}

install_steam_lsu() {
    header "Configurando linuxulator-steam-utils (LSU)"

    sysrc linux_enable="YES"
    kldload linux 2>/dev/null || true
    kldload linux64 2>/dev/null || true

    pkg install -y linux_base-rl9 linux-steam-utils 2>/dev/null || \
        warn "Alguns pacotes LSU nao disponiveis. Veja: https://github.com/shkhln/linuxulator-steam-utils"

    pkg install -y steam 2>/dev/null || warn "Pacote steam nao encontrado via pkg."

    msg "LSU configurado."
    info "No Steam: Propriedades do Jogo > Compatibilidade > FreeBSD Wine"
}

choose_steam_method() {
    header "Metodo de instalacao do Steam"
    printf "\n"
    printf "  1) steam-bottler  (recomendado)\n"
    printf "     Steam Windows via wine-proton, SEM Linuxulator.\n\n"
    printf "  2) linuxulator-steam-utils (LSU)\n"
    printf "     Steam Linux via camada de compatibilidade Linux.\n\n"
    printf "  3) Ambos\n\n"
    printf "  4) Pular\n\n"

    ask "Opcao [1]:"
    read STEAM_CHOICE
    [ -z "$STEAM_CHOICE" ] && STEAM_CHOICE=1
}

install_steam_by_choice() {
    case "$STEAM_CHOICE" in
        1) install_steam_bottler ;;
        2) install_steam_lsu ;;
        3) install_steam_bottler; install_steam_lsu ;;
        4) info "Steam pulado." ;;
        *) warn "Opcao invalida." ;;
    esac
}

# ------------------------------------------------------------------------------
install_extras() {
    header "Instalando extras de gaming"
    pkg install -y gamemode mangohud 2>/dev/null || true
    pkg install -y lutris 2>/dev/null || info "Lutris nao disponivel via pkg."
    pkg install -y joystick 2>/dev/null || true
    pkg install -y corefonts 2>/dev/null || \
        su -m "$MAIN_USER" -c "winetricks corefonts" 2>/dev/null || true
    msg "Extras instalados."
}

# ------------------------------------------------------------------------------
post_install_summary() {
    printf "\n"
    printf "${BOLD}${GREEN}==============================================\n"
    printf "  Instalacao Concluida!\n"
    printf "==============================================${RESET}\n\n"
    printf "  Driver GPU selecionado : opcao %s\n" "$DRIVER_CHOICE"
    printf "  Metodo Steam           : opcao %s\n\n" "$STEAM_CHOICE"
    printf "${BOLD}${YELLOW}Proximos passos:${RESET}\n\n"
    printf "  1. Reinicie o sistema\n"
    printf "       # reboot\n\n"
    printf "  2. Na tela do SDDM, selecione: Plasma (X11)\n\n"
    printf "  3. Para iniciar o Steam (steam-bottler):\n"
    printf "       \$ steam-bottler\n\n"
    printf "  4. Configurar steam-bottler:\n"
    printf "       \$ steam-bottler configure\n\n"
    printf "  5. Wine-Proton direto:\n"
    printf "       \$ WINEPREFIX=~/.wine-proton /usr/local/wine-proton/bin/wine programa.exe\n\n"
    printf "${BOLD}${YELLOW}Links uteis:${RESET}\n"
    printf "  https://github.com/es-j3/steam-bottler\n"
    printf "  https://github.com/shkhln/linuxulator-steam-utils\n"
    printf "  https://forums.freebsd.org/forums/multimedia-gaming.17/\n\n"
    printf "${GREEN}Bom gaming no FreeBSD!${RESET}\n\n"
}

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------
clear
printf "${BOLD}${CYAN}"
printf "╔══════════════════════════════════════════════╗\n"
printf "║   FreeBSD Gaming Setup                       ║\n"
printf "║   KDE + GPU Driver + Wine-Proton + Steam     ║\n"
printf "╚══════════════════════════════════════════════╝\n"
printf "${RESET}\n"

check_root
check_freebsd
detect_user

header "Atualizando repositorios"
pkg update || warn "Falha ao atualizar pkg, continuando..."
pkg upgrade -y || warn "Falha ao atualizar pacotes existentes."

detect_gpu
choose_driver

install_kde
install_gpu_driver
install_wine_proton

choose_steam_method
install_steam_by_choice

ask "Instalar utilitarios extras (MangoHud, GameMode, fontes)? [S/n]:"
read EXTRAS_CHOICE
case "$EXTRAS_CHOICE" in
    [Nn]*) info "Extras pulados." ;;
    *)     install_extras ;;
esac

post_install_summary
