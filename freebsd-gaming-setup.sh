#!/bin/sh
# ==============================================================================
#  FreeBSD Gaming Setup Script
#  Instala: KDE Plasma, drivers de GPU (NVIDIA/AMD/VMware/Intel), 
#           Wine-Proton, DXVK, Steam via Wine-Proton (steam-bottler)
#
#  Uso:
#    Como root:
#      fetch https://raw.githubusercontent.com/SEU_REPO/freebsd-gaming-setup/main/freebsd-gaming-setup.sh
#      sh freebsd-gaming-setup.sh
#
#    Ou via git:
#      pkg install -y git && git clone https://github.com/SEU_REPO/freebsd-gaming-setup
#      cd freebsd-gaming-setup && sh freebsd-gaming-setup.sh
#
#  Requisitos:
#    - FreeBSD 14.x ou 15.x (recomendado 14.3+ ou 15.0+)
#    - Executar como root
#    - Conexão com a internet
# ==============================================================================

set -e

# ------------------------------------------------------------------------------
# Cores para output
# ------------------------------------------------------------------------------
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
# Verificações iniciais
# ------------------------------------------------------------------------------
check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        err "Este script precisa ser executado como root. Use: su - ou sudo sh $0"
    fi
}

check_freebsd() {
    OS=$(uname -s)
    if [ "$OS" != "FreeBSD" ]; then
        err "Este script é exclusivo para FreeBSD. Sistema detectado: $OS"
    fi
    FREEBSD_VER=$(uname -r | cut -d. -f1)
    info "FreeBSD versão principal: $FREEBSD_VER"
    if [ "$FREEBSD_VER" -lt 14 ]; then
        warn "Versão do FreeBSD abaixo de 14. Podem ocorrer problemas de compatibilidade."
        warn "Recomendado: FreeBSD 14.3+ ou 15.0+"
    fi
}

detect_user() {
    # Tenta descobrir o usuário não-root principal
    MAIN_USER=""
    for u in $(ls /home 2>/dev/null); do
        MAIN_USER="$u"
        break
    done
    if [ -z "$MAIN_USER" ]; then
        ask "Informe o nome do usuário desktop (não-root):"
        read -r MAIN_USER
    fi
    if ! id "$MAIN_USER" >/dev/null 2>&1; then
        err "Usuário '$MAIN_USER' não encontrado."
    fi
    info "Usuário desktop detectado: $MAIN_USER"
}

# ------------------------------------------------------------------------------
# Detecção de GPU
# ------------------------------------------------------------------------------
detect_gpu() {
    header "Detecção de GPU"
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
        info "Ambiente virtual detectado (VMware/VirtualBox/QEMU)."
    else
        warn "GPU não identificada automaticamente."
        GPU_TYPE="unknown"
    fi
    
    # Também verifica se estamos em VM genérica
    if [ "$GPU_TYPE" = "unknown" ]; then
        if dmesg 2>/dev/null | grep -qi "vmware\|virtualbox\|qemu\|bhyve"; then
            GPU_TYPE="vmware"
            info "Hypervisor detectado via dmesg."
        fi
    fi
}

# ------------------------------------------------------------------------------
# Menu interativo de seleção de driver
# ------------------------------------------------------------------------------
choose_driver() {
    header "Seleção de Driver de GPU"
    
    printf "\n${BOLD}GPU detectada: %s${RESET}\n\n" "$GPU_TYPE"
    printf "Escolha o driver a instalar:\n\n"
    printf "  ${BOLD}1)${RESET} NVIDIA        (nvidia-driver + kmod)\n"
    printf "  ${BOLD}2)${RESET} AMD / ATI     (drm-kmod + xf86-video-amdgpu)\n"
    printf "  ${BOLD}3)${RESET} Intel         (drm-kmod + xf86-video-intel)\n"
    printf "  ${BOLD}4)${RESET} VMware Guest  (open-vm-tools + xf86-video-vmware)\n"
    printf "  ${BOLD}5)${RESET} VirtualBox Guest (virtualbox-ose-additions)\n"
    printf "  ${BOLD}6)${RESET} VESA/SCFB     (driver genérico, funciona em quase tudo)\n"
    printf "  ${BOLD}7)${RESET} Nenhum / Pular\n\n"

    # Sugestão baseada na detecção
    case "$GPU_TYPE" in
        nvidia)  SUGGESTED=1 ;;
        amd)     SUGGESTED=2 ;;
        intel)   SUGGESTED=3 ;;
        vmware)  SUGGESTED=4 ;;
        *)       SUGGESTED=6 ;;
    esac

    ask "Opção [sugerido: $SUGGESTED]:"
    read -r DRIVER_CHOICE
    [ -z "$DRIVER_CHOICE" ] && DRIVER_CHOICE="$SUGGESTED"
}

# ------------------------------------------------------------------------------
# Instalação de drivers
# ------------------------------------------------------------------------------
install_driver_nvidia() {
    header "Instalando driver NVIDIA"
    
    # Usa repositório 'latest' para evitar conflito de versões de kmod
    info "Configurando repositório 'latest' para pacotes NVIDIA consistentes..."
    mkdir -p /usr/local/etc/pkg/repos
    cat > /usr/local/etc/pkg/repos/FreeBSD.conf << 'EOF'
FreeBSD: {
  url: "pkg+https://pkg.FreeBSD.org/${ABI}/latest",
  mirror_type: "srv",
  signature_type: "fingerprints",
  fingerprints: "/usr/share/keys/pkg",
  enabled: yes
}
EOF
    pkg update -f

    pkg install -y nvidia-driver nvidia-drm-kmod nvidia-settings nvidia-xconfig linux-nvidia-libs

    # Configura módulos do kernel
    sysrc kld_list+="nvidia-modeset"
    
    # Cria xorg.conf mínimo para NVIDIA
    mkdir -p /usr/local/etc/X11/xorg.conf.d
    cat > /usr/local/etc/X11/xorg.conf.d/10-nvidia.conf << 'EOF'
Section "Device"
    Identifier "NVIDIA Card"
    Driver     "nvidia"
EndSection
EOF

    # Habilita linux compat (necessário para libs NVIDIA)
    sysrc linux_enable="YES"
    kldload linux 2>/dev/null || true
    kldload linux64 2>/dev/null || true

    msg "Driver NVIDIA instalado."
    warn "Será necessário reiniciar para ativar o módulo do kernel."
}

install_driver_amd() {
    header "Instalando driver AMD/ATI"
    
    # drm-kmod contém o amdgpu KMS driver
    pkg install -y drm-kmod xf86-video-amdgpu mesa-dri mesa-libs vulkan-loader

    # Carrega drm automaticamente no boot
    sysrc kld_list+="amdgpu"
    
    # Adiciona usuário ao grupo video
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

    # xorg.conf para VMware
    mkdir -p /usr/local/etc/X11/xorg.conf.d
    cat > /usr/local/etc/X11/xorg.conf.d/10-vmware.conf << 'EOF'
Section "Device"
    Identifier "VMware SVGA"
    Driver     "vmware"
EndSection
Section "InputDevice"
    Identifier "VMware Mouse"
    Driver     "vmmouse"
EndSection
EOF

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
    header "Instalando driver VESA/SCFB (genérico)"
    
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
        7) info "Instalação de driver pulada." ;;
        *) warn "Opção inválida, pulando driver." ;;
    esac
}

# ------------------------------------------------------------------------------
# Instalação do KDE Plasma + Xorg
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

    # Habilita serviços
    sysrc dbus_enable="YES"
    sysrc sddm_enable="YES"
    sysrc hald_enable="YES" 2>/dev/null || true

    # Polkit: permite que usuários do grupo wheel/operator façam shutdown no KDE
    mkdir -p /usr/local/etc/polkit-1/rules.d
    cat > /usr/local/etc/polkit-1/rules.d/40-wheel-group.rules << 'EOF'
polkit.addRule(function(action, subject) {
    if (subject.isInGroup("operator")) {
        return polkit.Result.YES;
    }
});
EOF

    # Adiciona usuário ao grupo operator para poder usar polkit no KDE
    pw groupmod operator -m "$MAIN_USER" 2>/dev/null || true
    pw groupmod video -m "$MAIN_USER" 2>/dev/null || true
    pw groupmod wheel -m "$MAIN_USER" 2>/dev/null || true

    msg "KDE Plasma instalado com sucesso."
}

# ------------------------------------------------------------------------------
# Instalação de Wine-Proton + DXVK + Ferramentas de gaming
# ------------------------------------------------------------------------------
install_wine_proton() {
    header "Instalando Wine-Proton + ferramentas de gaming"

    # wine-proton: fork do Wine com patches Proton (Valve) para FreeBSD
    pkg install -y \
        wine-proton \
        winetricks \
        vulkan-loader \
        vulkan-tools \
        mesa-vulkan-layers \
        libGL \
        mesa-dri \
        mesa-libs

    # DXVK (DirectX → Vulkan): disponível via pkg no FreeBSD
    pkg install -y dxvk 2>/dev/null || warn "DXVK não encontrado via pkg, tentando ports..."

    # VKD3D-Proton para DirectX 12 (experimental)
    pkg install -y vkd3d-proton 2>/dev/null || warn "vkd3d-proton não disponível, pode ser necessário compilar."

    # Configura WINEPREFIX padrão para o usuário
    WINE_PREFIX_DIR="/home/$MAIN_USER/.wine-proton"
    if [ ! -d "$WINE_PREFIX_DIR" ]; then
        info "Inicializando WINEPREFIX em $WINE_PREFIX_DIR ..."
        su -m "$MAIN_USER" -c "WINEPREFIX=$WINE_PREFIX_DIR /usr/local/wine-proton/bin/wine wineboot --init" 2>/dev/null || \
            warn "Não foi possível inicializar o WINEPREFIX agora. Faça isso após reiniciar como usuário normal."
    fi

    msg "Wine-Proton instalado."
}

# ------------------------------------------------------------------------------
# Instalação do Steam via steam-bottler (Wine-Proton, sem Linuxulator)
# ------------------------------------------------------------------------------
install_steam() {
    header "Instalando Steam via steam-bottler (Wine-Proton)"

    info "steam-bottler usa wine-proton para rodar Steam nativamente no FreeBSD"
    info "sem necessidade do subsistema Linux (Linuxulator)."
    info ""
    info "Repositório oficial: https://github.com/es-j3/steam-bottler"

    # Baixa e instala o pacote steam-bottler
    STEAM_PKG_URL="https://github.com/es-j3/steam-bottler/releases/download/1.0.8/steam-bottler-1.0.8.pkg"
    STEAM_PKG_TMP="/tmp/steam-bottler.pkg"

    info "Baixando steam-bottler..."
    fetch -o "$STEAM_PKG_TMP" "$STEAM_PKG_URL" 2>/dev/null || \
        fetch --no-verify-peer -o "$STEAM_PKG_TMP" "$STEAM_PKG_URL" 2>/dev/null || \
        {
            warn "Não foi possível baixar steam-bottler automaticamente."
            warn "Baixe manualmente: $STEAM_PKG_URL"
            warn "Depois instale com: pkg install /tmp/steam-bottler.pkg"
            return 1
        }

    pkg install -y "$STEAM_PKG_TMP" || pkg add "$STEAM_PKG_TMP"
    rm -f "$STEAM_PKG_TMP"

    # Instala o Steam dentro do bottle como o usuário desktop
    info "Instalando Steam dentro do bottle de wine-proton..."
    su -m "$MAIN_USER" -c "steam-bottler install" 2>/dev/null || \
        warn "Execute como $MAIN_USER: steam-bottler install"

    msg "steam-bottler instalado."
    info "Para iniciar o Steam: execute 'steam-bottler' como usuário $MAIN_USER"
    info "Para configurar: steam-bottler configure"
}

# ------------------------------------------------------------------------------
# Configuração do linuxulator-steam-utils (alternativa: Steam nativo Linux no FreeBSD)
# ------------------------------------------------------------------------------
install_steam_lsu() {
    header "Configurando linuxulator-steam-utils (LSU) como alternativa ao steam-bottler"
    
    info "LSU permite rodar o cliente Steam Linux no FreeBSD com wine-proton como backend."
    info "Repositório: https://github.com/shkhln/linuxulator-steam-utils"

    # Habilita compatibilidade Linux
    sysrc linux_enable="YES"
    kldload linux 2>/dev/null || true
    kldload linux64 2>/dev/null || true

    pkg install -y \
        linux_base-rl9 \
        linux-steam-utils \
        steam 2>/dev/null || \
    pkg install -y \
        linux_base-rl9 \
        linux-steam-utils 2>/dev/null || \
        warn "Alguns pacotes do LSU não estão disponíveis. Verifique: https://github.com/shkhln/linuxulator-steam-utils"

    msg "LSU configurado."
    info "Para usar: Abra o Steam > Propriedades do Jogo > Compatibilidade > 'FreeBSD Wine (emulators/wine-proton)'"
}

# ------------------------------------------------------------------------------
# Menu de escolha do método Steam
# ------------------------------------------------------------------------------
choose_steam_method() {
    header "Método de instalação do Steam"
    printf "\n"
    printf "  ${BOLD}1)${RESET} steam-bottler  ${GREEN}(recomendado)${RESET}\n"
    printf "     Steam Windows rodando via wine-proton em bottle isolado.\n"
    printf "     SEM Linuxulator. Mais estável para jogos Windows.\n\n"
    printf "  ${BOLD}2)${RESET} linuxulator-steam-utils (LSU)\n"
    printf "     Steam Linux rodando via camada de compatibilidade Linux.\n"
    printf "     Suporta jogos Linux nativos + wine-proton via FreeBSD Wine.\n\n"
    printf "  ${BOLD}3)${RESET} Ambos\n\n"
    printf "  ${BOLD}4)${RESET} Pular\n\n"

    ask "Opção [1]:"
    read -r STEAM_CHOICE
    [ -z "$STEAM_CHOICE" ] && STEAM_CHOICE=1
}

install_steam_by_choice() {
    case "$STEAM_CHOICE" in
        1) install_steam ;;
        2) install_steam_lsu ;;
        3) install_steam; install_steam_lsu ;;
        4) info "Instalação do Steam pulada." ;;
        *) warn "Opção inválida." ;;
    esac
}

# ------------------------------------------------------------------------------
# Ferramentas extras de gaming e utilitários
# ------------------------------------------------------------------------------
install_extras() {
    header "Instalando utilitários extras de gaming"

    pkg install -y \
        gamemode \
        mangohud 2>/dev/null || true

    # Lutris (lançador de jogos) se disponível
    pkg install -y lutris 2>/dev/null || \
        info "Lutris não disponível via pkg. Pode instalar via ports se desejar."

    # Controles / joystick
    pkg install -y \
        joystick 2>/dev/null || true

    # Fontes Microsoft (necessário para muitos jogos Windows via Wine)
    pkg install -y \
        corefonts 2>/dev/null || \
    winetricks corefonts 2>/dev/null || true

    msg "Extras instalados."
}

# ------------------------------------------------------------------------------
# Resumo final e instruções pós-instalação
# ------------------------------------------------------------------------------
post_install_summary() {
    header "Instalação Concluída!"
    
    printf "\n${BOLD}${GREEN}===============================================${RESET}\n"
    printf "${BOLD}  Resumo do que foi instalado:${RESET}\n"
    printf "${BOLD}${GREEN}===============================================${RESET}\n\n"
    
    printf "  ${CYAN}• KDE Plasma 6${RESET} com SDDM (login gráfico)\n"
    printf "  ${CYAN}• Driver GPU:${RESET} opção $DRIVER_CHOICE selecionada\n"
    printf "  ${CYAN}• Wine-Proton${RESET} com DXVK para jogos DirectX\n"
    printf "  ${CYAN}• Steam:${RESET} método $STEAM_CHOICE selecionado\n\n"

    printf "${BOLD}${YELLOW}Próximos passos:${RESET}\n\n"
    
    printf "  1. ${BOLD}Reinicie o sistema:${RESET}\n"
    printf "     # reboot\n\n"
    
    printf "  2. ${BOLD}O SDDM deve iniciar automaticamente.${RESET}\n"
    printf "     Se não iniciar: service sddm start\n"
    printf "     Na tela de login, selecione: ${BOLD}Plasma (X11)${RESET}\n\n"
    
    printf "  3. ${BOLD}Para iniciar o Steam (steam-bottler):${RESET}\n"
    printf "     $ steam-bottler\n\n"
    
    printf "  4. ${BOLD}Para configurar o Steam:${RESET}\n"
    printf "     $ steam-bottler configure\n\n"
    
    printf "  5. ${BOLD}Para ativar wine-proton para um jogo no Steam (LSU):${RESET}\n"
    printf "     Jogo > Propriedades > Compatibilidade > 'FreeBSD Wine'\n\n"
    
    printf "  6. ${BOLD}Variáveis úteis para wine-proton:${RESET}\n"
    printf "     WINEPREFIX=~/.wine-proton\n"
    printf "     WINE=/usr/local/wine-proton/bin/wine\n\n"

    printf "${BOLD}${YELLOW}Dicas para jogos:${RESET}\n\n"
    printf "  • ${BOLD}DXVK${RESET}: ativo automaticamente pelo wine-proton (DirectX 9/10/11 → Vulkan)\n"
    printf "  • ${BOLD}VKD3D${RESET}: para DirectX 12 → Vulkan (experimental no FreeBSD)\n"
    printf "  • ${BOLD}Compatibilidade${RESET}: https://github.com/shkhln/linuxulator-steam-utils/wiki\n"
    printf "  • ${BOLD}Forum de gaming FreeBSD${RESET}: https://forums.freebsd.org/forums/multimedia-gaming.17/\n"
    printf "  • ${BOLD}Discord FreeBSD #gaming${RESET}: discord.gg/freebsd\n\n"

    printf "${BOLD}${YELLOW}Aviso sobre drivers NVIDIA no FreeBSD 15:${RESET}\n"
    printf "  Use o repositório 'latest' (já configurado por este script).\n"
    printf "  O repositório 'quarterly' pode ter versões de kmod incompatíveis.\n\n"
    
    printf "${GREEN}Bom gaming no FreeBSD! \o/${RESET}\n\n"
}

# ------------------------------------------------------------------------------
# MAIN
# ------------------------------------------------------------------------------
main() {
    clear
    printf "${BOLD}${CYAN}"
    printf "╔══════════════════════════════════════════════════════╗\n"
    printf "║        FreeBSD Gaming Setup — by freebsd-gaming      ║\n"
    printf "║  KDE + GPU Driver + Wine-Proton + Steam              ║\n"
    printf "╚══════════════════════════════════════════════════════╝\n"
    printf "${RESET}\n"

    check_root
    check_freebsd
    detect_user
    
    # Atualiza pkg
    header "Atualizando repositórios de pacotes"
    pkg update || warn "Não foi possível atualizar pkg. Continuando..."
    pkg upgrade -y || warn "Não foi possível atualizar pacotes existentes."

    # Detecta GPU e pede escolha
    detect_gpu
    choose_driver

    # KDE Plasma
    install_kde

    # Driver de GPU
    install_gpu_driver

    # Wine-Proton
    install_wine_proton

    # Steam
    choose_steam_method
    install_steam_by_choice

    # Extras opcionais
    ask "Instalar utilitários extras (MangoHud, GameMode, Lutris, fontes)? [S/n]:"
    read -r EXTRAS_CHOICE
    case "$EXTRAS_CHOICE" in
        [Nn]*) info "Extras pulados." ;;
        *)     install_extras ;;
    esac

    post_install_summary
}

main "$@"
