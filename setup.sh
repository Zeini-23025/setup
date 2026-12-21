#!/usr/bin/env bash
# ===========================================================
# 🚀 Arch / Manjaro Setup Script - Version Optimisée
#    À lancer après archinstall (profil KDE Plasma conseillé)
# ===========================================================
set -e  # stop on error
set -u  # treat unset vars as error

# Couleurs pour l'output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Fonction pour logger
log_info() {
    echo -e "${GREEN}[✓]${NC} $1"
}

log_warn() {
    echo -e "${YELLOW}[!]${NC} $1"
}

log_error() {
    echo -e "${RED}[✗]${NC} $1"
}

# --needed : ne réinstalle pas ce qui est déjà à jour
pac_install() {
    sudo pacman -S --needed --noconfirm "$@"
}

# makepkg refuse de tourner en root
if [ "$(id -u)" -eq 0 ]; then
    log_error "Run this script as your normal user (with sudo rights), not as root"
    exit 1
fi

# -----------------------------------------------------------
# 🔄 Mise à jour du système
# -----------------------------------------------------------
# multilib (32 bits) est désactivé par défaut, mais requis par Steam
if ! grep -q '^\[multilib\]' /etc/pacman.conf; then
    log_info "Enabling multilib repository..."
    sudo sed -i '/^#\[multilib\]$/,/^#Include/ s/^#//' /etc/pacman.conf
    # Section absente (ex: image Docker) : on l'ajoute
    if ! grep -q '^\[multilib\]' /etc/pacman.conf; then
        printf '\n[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' | sudo tee -a /etc/pacman.conf > /dev/null
    fi
fi

log_info "Updating system..."
sudo pacman -Syu --noconfirm

# -----------------------------------------------------------
# 🛠  Packages de base
# -----------------------------------------------------------
log_info "Installing essential packages..."
pac_install \
    git curl wget unzip zip \
    htop fastfetch \
    base-devel vim nano \
    openssh github-cli pacman-contrib \
    noto-fonts noto-fonts-extra noto-fonts-emoji ttf-jetbrains-mono-nerd \
    sl lolcat cava

# -----------------------------------------------------------
# 🖥️  Pilotes (détection automatique du matériel)
# -----------------------------------------------------------
install_drivers() {
    local dev class vendor id
    local intel_gpu=0 amd_gpu=0 nvidia_id=0
    local pkgs=(linux-firmware sof-firmware bluez bluez-utils)

    for dev in /sys/bus/pci/devices/*; do
        [ -r "$dev/class" ] || continue
        read -r class < "$dev/class"
        [[ $class == 0x03* ]] || continue   # 0x03 = carte graphique
        read -r vendor < "$dev/vendor"
        read -r id < "$dev/device"
        case "$vendor" in
            0x8086) intel_gpu=1 ;;
            0x1002) amd_gpu=1 ;;
            0x10de) nvidia_id=$((id)) ;;
        esac
    done

    if grep -q GenuineIntel /proc/cpuinfo; then
        pkgs+=(intel-ucode)
    elif grep -q AuthenticAMD /proc/cpuinfo; then
        pkgs+=(amd-ucode)
    fi

    if [ "$intel_gpu" -eq 1 ]; then
        pkgs+=(vulkan-intel lib32-vulkan-intel intel-media-driver)
    fi
    if [ "$amd_gpu" -eq 1 ]; then
        pkgs+=(vulkan-radeon lib32-vulkan-radeon)
    fi

    if [ "$nvidia_id" -ne 0 ]; then
        if [ "$nvidia_id" -lt $((0x1e00)) ]; then
            log_warn "NVIDIA card older than GTX 16xx/RTX: install its legacy driver manually"
        else
            pkgs+=(nvidia-utils lib32-nvidia-utils nvidia-prime)
            # Garde le module déjà choisi dans archinstall, s'il y en a un
            if pacman -Qq | grep -qE '^nvidia(-open)?(-dkms|-lts)?$'; then
                log_info "NVIDIA kernel module already installed"
            else
                local file kernel kernels=()
                for file in /usr/lib/modules/*/pkgbase; do
                    [ -r "$file" ] || continue
                    read -r kernel < "$file"
                    kernels+=("$kernel")
                done
                if [ "${kernels[*]}" = "linux" ]; then
                    pkgs+=(nvidia-open)
                else
                    # linux-lts, linux-zen, ... : module compilé via DKMS
                    pkgs+=(nvidia-open-dkms "${kernels[@]/%/-headers}")
                fi
            fi
        fi
    fi

    pac_install "${pkgs[@]}" || return 1
    sudo systemctl enable --now bluetooth
}

if grep -q '^ID=manjaro' /etc/os-release; then
    log_warn "Manjaro detected: use 'sudo mhwd -a pci nonfree 0300' for graphics drivers"
else
    log_info "Installing hardware drivers..."
    install_drivers || log_error "Driver installation failed (continuing...)"
fi

# Profils d'énergie dans KDE (sauf si une alternative est déjà installée)
if ! pacman -Qq | grep -qE '^(tlp|tuned-ppd|power-profiles-daemon)$'; then
    pac_install power-profiles-daemon
    sudo systemctl enable --now power-profiles-daemon
fi

# -----------------------------------------------------------
# 🧠 Installation de yay (AUR helper)
# -----------------------------------------------------------
if ! command -v yay &> /dev/null; then
    log_info "Installing yay..."
    yay_dir="$(mktemp -d)"
    git clone https://aur.archlinux.org/yay.git "$yay_dir/yay"
    (cd "$yay_dir/yay" && makepkg -si --noconfirm)
    rm -rf "$yay_dir"
    log_info "yay installed successfully"
else
    log_info "yay already installed"
fi

# -----------------------------------------------------------
# 💻 Outils de développement
# -----------------------------------------------------------
log_info "Installing development tools..."
pac_install \
    gcc make cmake \
    php composer \
    python python-pip uv \
    jdk-openjdk \
    nodejs npm \
    mariadb docker docker-compose docker-buildx

# Configuration MariaDB
if ! systemctl is-active --quiet mariadb; then
    if ! sudo test -d /var/lib/mysql/mysql; then
        log_info "Initializing MariaDB..."
        sudo mariadb-install-db --user=mysql --basedir=/usr --datadir=/var/lib/mysql
    fi
    sudo systemctl enable --now mariadb
    log_warn "Run 'sudo mariadb-secure-installation' to secure MariaDB"
fi

# -----------------------------------------------------------
# 🌐 Navigateurs & Applications
# -----------------------------------------------------------
log_info "Installing desktop apps..."
pac_install firefox
pac_install steam || log_error "steam installation failed (continuing...)"

# Paquets AUR : pas de --noconfirm, pour pouvoir relire les PKGBUILD
AUR_PACKAGES=(
    "visual-studio-code-bin"
    "postman-bin"
    "pipes.sh"
)

log_warn "AUR packages are user-made: review each PKGBUILD when yay asks"
for pkg in "${AUR_PACKAGES[@]}"; do
    if yay -S --needed "$pkg"; then
        log_info "$pkg installed"
    else
        log_error "$pkg installation failed (continuing...)"
    fi
done

# -----------------------------------------------------------
# ⚙️  Zsh + Oh My Zsh
# -----------------------------------------------------------
log_info "Installing Zsh + Oh My Zsh..."
pac_install zsh zsh-autosuggestions zsh-syntax-highlighting

# Installation Oh My Zsh
if [ ! -d "$HOME/.oh-my-zsh" ]; then
    log_info "Installing Oh My Zsh..."
    sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
    log_info "Oh My Zsh installed"
fi

# Configuration du thème et des plugins
if [ -f "$HOME/.zshrc" ]; then
    sed -i 's/^ZSH_THEME=.*/ZSH_THEME="bira"/' "$HOME/.zshrc"
    # Remplace seulement la liste par défaut, pas une liste personnalisée
    sed -i 's/^plugins=(git)$/plugins=(git docker docker-compose npm node python)/' "$HOME/.zshrc"

    # zsh-syntax-highlighting doit être chargé en dernier
    for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
        if ! grep -q "$plugin" "$HOME/.zshrc"; then
            printf '\nsource /usr/share/zsh/plugins/%s/%s.zsh\n' "$plugin" "$plugin" >> "$HOME/.zshrc"
        fi
    done
    log_info "Zsh theme and plugins configured"
fi

# Changement du shell par défaut
# Chemin fixe : il doit figurer dans /etc/shells (command -v peut donner /usr/sbin/zsh)
zsh_path="/usr/bin/zsh"
if [ "$(getent passwd "$USER" | cut -d: -f7)" != "$zsh_path" ]; then
    if sudo chsh -s "$zsh_path" "$USER"; then
        log_warn "Zsh will be active after logout/login"
    else
        log_error "Could not change the default shell (continuing...)"
    fi
fi

# -----------------------------------------------------------
# 🐳 Configuration Docker
# -----------------------------------------------------------
log_info "Configuring Docker..."
sudo systemctl enable --now docker

# Ajout de l'utilisateur au groupe docker
if ! id -nG "$USER" | grep -qw docker; then
    sudo usermod -aG docker "$USER"
    log_warn "Logout and login again to use Docker without sudo"
fi

# -----------------------------------------------------------
# 🎨 Configuration supplémentaire (optionnel)
# -----------------------------------------------------------
log_info "Additional configurations..."

# Git config basique
if [ ! -f "$HOME/.gitconfig" ]; then
    read -p "Configure Git? (y/n): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        read -p "Git username: " -r git_user
        read -p "Git email: " -r git_email
        git config --global user.name "$git_user"
        git config --global user.email "$git_email"
        log_info "Git configured"
    fi
fi

# -----------------------------------------------------------
# 🧼 Nettoyage
# -----------------------------------------------------------
log_info "Cleaning up..."
# Garde les 3 dernières versions de chaque paquet (utile pour un downgrade)
sudo paccache -r || log_warn "Cache cleanup failed"

# -----------------------------------------------------------
# 🎉 Terminé
# -----------------------------------------------------------
echo ""
echo "╔════════════════════════════════════════╗"
echo "║  ✅ Installation terminée !            ║"
echo "╚════════════════════════════════════════╝"
echo ""
log_warn "Actions recommandées:"
echo "  1. Vérifie les erreurs [✗] éventuelles ci-dessus"
echo "  2. Redémarre ton système: reboot"
echo "  3. Sécurise MariaDB: sudo mariadb-secure-installation"
echo "  4. Lance un jeu/une app sur la carte NVIDIA: prime-run <commande>"
echo ""
echo "🚀 Profite bien de ton nouveau setup!"
