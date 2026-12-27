#!/usr/bin/env bash
set -euo pipefail

BOOTSTRAP_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=install/install-ui.sh
source "$BOOTSTRAP_DIR/install/install-ui.sh"

# Install a minimal Artix dinit system from the live ISO and boot it directly
# through UEFI as a unified kernel image (UKI). This script erases the selected disk.

readonly USERNAME=araaha
readonly TIMEZONE=Canada/Eastern
readonly LOCALE=en_CA.UTF-8
readonly REPOSITORY=https://github.com/araaha/dotfiles
readonly TARGET=/mnt
readonly PACMAN_PARALLEL_DOWNLOADS=100
readonly -a KERNEL_PARAMETERS=(
    rw
    quiet
    splash
    vt.cur_default=0x200011
    vt.global_cursor_default=0
    cpufreq.default_governor=powersave
)
readonly -a PREREQUISITE_PACKAGES=(
    artools-base
    cryptsetup
    dosfstools
    e2fsprogs
    efibootmgr
    git
    gptfdisk
    lvm2
    parted
)
# Names used when encryption is selected: one LUKS container holding an LVM
# volume group, so a single passphrase unlocks both root and /home.
readonly CRYPT_NAME=cryptlvm
readonly VOLUME_GROUP=artix
# Path of the unified kernel image inside the EFI System Partition.
readonly UKI_PATH=EFI/Linux/artix-linux.efi

DISK=${1:-}
HOSTNAME=${2:-}
BOOT_SIZE=256M
ROOT_SIZE=50G
ENCRYPT=no
NETWORK_MODE=wifi
NETWORK_SERVICE=iwd
FIRMWARE_PACKAGES=()
ESP=""
ROOT=""
HOME_PARTITION=""
LUKS_PARTITION=""
MICROCODE_PACKAGE=""
MOUNTED=false

print_readonly_variables() {
    step "Read-only configuration"
    ui_variables USERNAME TIMEZONE LOCALE REPOSITORY TARGET NETWORK_CONFIG \
        PACMAN_PARALLEL_DOWNLOADS KERNEL_PARAMETERS PREREQUISITE_PACKAGES
}

contains() {
    local needle=$1 item
    shift
    for item in "$@"; do
        [[ "$item" == "$needle" ]] && return 0
    done
    return 1
}

usage() {
    echo "Usage: sudo $0 /dev/DEVICE [HOSTNAME]"
    echo "Example: sudo $0 /dev/nvme0n1 atlas"
}

check_invocation() {
    (( EUID == 0 )) || die "Run this script as root from an Artix live ISO."
    [[ -n "$DISK" ]] || { usage; exit 2; }
    [[ -d /sys/firmware/efi/efivars ]] || die "The ISO was not booted in UEFI mode."
    [[ -r /etc/os-release ]] || die "Could not identify the live environment."

    # shellcheck source=/dev/null
    source /etc/os-release
    [[ "${ID:-}" == artix ]] || die "Run this script from an Artix live ISO."
    require_command pacman grep sed
}

enable_pacman_parallel_downloads() {
    local config=$1

    [[ -f "$config" ]] || die "Missing pacman configuration: $config"
    if grep -Eq '^[#[:space:]]*ParallelDownloads[[:space:]]*=' "$config"; then
        sed -Ei \
            "s/^[#[:space:]]*ParallelDownloads[[:space:]]*=.*$/ParallelDownloads = $PACMAN_PARALLEL_DOWNLOADS/" \
            "$config"
    else
        sed -i "/^\[options\]$/a ParallelDownloads = $PACMAN_PARALLEL_DOWNLOADS" "$config"
    fi
}

install_prerequisites() {
    enable_pacman_parallel_downloads /etc/pacman.conf
    pacman -Sy --needed --noconfirm "${PREREQUISITE_PACKAGES[@]}"
    # Gum is optional; a live ISO may not have it in its configured repositories.
    if [[ ${DOTFILES_PLAIN:-0} != 1 ]] && ! command -v gum >/dev/null; then
        if pacman -Si gum >/dev/null 2>&1; then
            pacman -S --needed --noconfirm gum || \
                printf 'Gum could not be installed; using text prompts.\n' >&2
        fi
    fi
}

cleanup() {
    if [[ "$MOUNTED" == true ]]; then
        rm -f "$TARGET/etc/sudoers.d/bootstrap"
        umount -R "$TARGET" 2>/dev/null || true
    fi
    # Only set once this script has started creating the container.
    if [[ -n "$LUKS_PARTITION" && -b "/dev/mapper/$CRYPT_NAME" ]]; then
        vgchange -an "$VOLUME_GROUP" >/dev/null 2>&1 || true
        cryptsetup close "$CRYPT_NAME" || true
    fi
}

check_prerequisites() {
    [[ -b "$DISK" ]] || die "Not a block device: $DISK"
    [[ "$(lsblk -dnro TYPE "$DISK")" == disk ]] || die "Select a whole disk, not a partition."
    [[ "$(lsblk -dnro RO "$DISK")" == 0 ]] || die "The selected disk is read-only."
    if lsblk -nrpo MOUNTPOINT "$DISK" | awk 'NF { found = 1 } END { exit !found }'; then
        die "The selected disk or one of its partitions is mounted."
    fi
    mountpoint -q "$TARGET" && die "$TARGET is already mounted."

    require_command artix-chroot basestrap blkid cryptsetup efibootmgr fstabgen git \
        lsblk lvcreate mkfs.ext4 mkfs.fat mount mountpoint partprobe pvcreate sgdisk \
        udevadm umount vgchange vgcreate vgs

    case "$(awk -F ': ' '/vendor_id/ { print $2; exit }' /proc/cpuinfo)" in
        AuthenticAMD)
            MICROCODE_PACKAGE=amd-ucode
            ;;
        GenuineIntel)
            MICROCODE_PACKAGE=intel-ucode
            ;;
        *) die "Only AMD and Intel x86_64 CPUs are supported." ;;
    esac
}

normalize_partition_size() {
    local value=${1^^}

    value=${value%IB}
    value=${value%B}
    [[ "$value" =~ ^[1-9][0-9]*[MGT]$ ]] || \
        die "Invalid size '$1'; use a value such as 256M, 50G, or 1T."
    printf '%s\n' "$value"
}

prompt_hostname() {
    if [[ -z "$HOSTNAME" ]]; then
        HOSTNAME=$(ui_input 'Hostname') || die "Hostname selection cancelled."
    fi
    [[ "$HOSTNAME" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || die "Invalid hostname: $HOSTNAME"
}

prompt_partition_sizes() {
    local input
    input=$(ui_input 'Boot partition size' "$BOOT_SIZE") || die "Partition selection cancelled."
    BOOT_SIZE=$(normalize_partition_size "$input")
    input=$(ui_input 'Root partition size' "$ROOT_SIZE") || die "Partition selection cancelled."
    ROOT_SIZE=$(normalize_partition_size "$input")
}

prompt_encryption() {
    ENCRYPT=$(ui_choose 'Encrypt root and /home with LUKS' no yes) || \
        die "Encryption selection cancelled."
    [[ "$ENCRYPT" == yes ]] || return 0

    # Check for name clashes now, while the disk is still untouched.
    [[ ! -e "/dev/mapper/$CRYPT_NAME" ]] || die "/dev/mapper/$CRYPT_NAME is already in use."
    if vgs "$VOLUME_GROUP" >/dev/null 2>&1; then
        die "An LVM volume group named '$VOLUME_GROUP' already exists."
    fi
}

prompt_network_mode() {
    NETWORK_MODE=$(ui_choose 'Network connection' wifi ethernet) || die "Network selection cancelled."
    NETWORK_SERVICE=$(network_service "$NETWORK_MODE") || die "Invalid network selection: $NETWORK_MODE"
}

prompt_firmware_packages() {
    local packages selected package defaults=""
    local -a available
    packages=$(pacman -Slq) || die "Could not list available firmware packages."
    mapfile -t available < <(printf '%s\n' "$packages" |
        LC_ALL=C sort -u | awk '/^linux-firmware(-[a-z0-9-]+)?$/')
    (( ${#available[@]} > 0 )) || die "No linux-firmware packages found in configured repositories."

    # Preserve the previous machine's defaults when those packages are available.
    for package in linux-firmware-amdgpu linux-firmware-mediatek; do
        contains "$package" "${available[@]}" && defaults+="${defaults:+,}$package"
    done
    if [[ -z "$defaults" ]] && contains linux-firmware "${available[@]}"; then
        defaults=linux-firmware
    fi
    printf 'Select firmware for your GPU, network, and other devices.\n' >&2
    printf 'linux-firmware is the broad meta-package; individual packages keep installation smaller.\n' >&2
    selected=$(ui_choose_many 'Firmware packages (Tab to select, Enter to accept)' \
        "$defaults" "${available[@]}") || die "Firmware selection cancelled or invalid."
    FIRMWARE_PACKAGES=()
    while IFS= read -r package; do
        [[ -n "$package" ]] || continue
        contains "$package" "${available[@]}" || die "Unavailable firmware package: $package"
        contains "$package" "${FIRMWARE_PACKAGES[@]}" || FIRMWARE_PACKAGES+=("$package")
    done <<< "$selected"
    (( ${#FIRMWARE_PACKAGES[@]} > 0 )) || die "Select at least one firmware package."
}

confirm_disk_erasure() {
    local confirmation

    echo
    lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL "$DISK"
    echo
    echo "This will permanently erase $DISK and create:"
    echo "  partition 1: $BOOT_SIZE FAT32 EFI System Partition mounted at /boot"
    if [[ "$ENCRYPT" == yes ]]; then
        echo "  partition 2: remaining space as a LUKS2 encrypted container with:"
        echo "    $ROOT_SIZE ext4 root filesystem"
        echo "    remaining space as an ext4 /home filesystem"
    else
        echo "  partition 2: $ROOT_SIZE ext4 root filesystem"
        echo "  partition 3: remaining space as an ext4 /home filesystem"
    fi
    echo "  network: $NETWORK_MODE"
    echo "  firmware: ${FIRMWARE_PACKAGES[*]}"
    confirmation=$(ui_input "Type 'ERASE $DISK' to continue") || die "Disk erasure cancelled."
    [[ "$confirmation" == "ERASE $DISK" ]] || die "Confirmation did not match; disk was not modified."
}

partition_path() {
    lsblk -lnpo NAME,PARTN "$DISK" | awk -v number="$1" '$2 == number { print $1; exit }'
}

create_encrypted_volumes() {
    local attempt
    echo "Choose the disk encryption passphrase. It cannot be recovered if lost."
    for attempt in 1 2 3; do
        cryptsetup luksFormat --batch-mode --verify-passphrase --type luks2 \
            --sector-size 4096 "$LUKS_PARTITION" && break
        (( attempt < 3 )) || die "Could not create the encrypted container."
    done
    echo "Enter the passphrase again to unlock the new container."
    # Store the TRIM setting in the LUKS2 header so it also applies at every boot.
    # This reveals which blocks are unused, but not their contents.
    cryptsetup open --allow-discards --persistent "$LUKS_PARTITION" "$CRYPT_NAME"

    pvcreate "/dev/mapper/$CRYPT_NAME"
    vgcreate "$VOLUME_GROUP" "/dev/mapper/$CRYPT_NAME"
    lvcreate --yes --size "$ROOT_SIZE" --name root "$VOLUME_GROUP"
    lvcreate --yes --extents 100%FREE --name home "$VOLUME_GROUP"
    udevadm settle
    ROOT="/dev/mapper/$VOLUME_GROUP-root"
    HOME_PARTITION="/dev/mapper/$VOLUME_GROUP-home"
}

partition_disk() {
    local -a layout=(--new=1:0:+"$BOOT_SIZE" --typecode=1:ef00 --change-name=1:EFI)
    if [[ "$ENCRYPT" == yes ]]; then
        layout+=(--new=2:0:0 --typecode=2:8309 --change-name=2:ArtixLUKS)
    else
        layout+=(
            --new=2:0:+"$ROOT_SIZE" --typecode=2:8300 --change-name=2:Artix
            --new=3:0:0 --typecode=3:8300 --change-name=3:Home
        )
    fi

    sgdisk --zap-all "$DISK"
    sgdisk "${layout[@]}" "$DISK"
    partprobe "$DISK"
    udevadm settle

    ESP=$(partition_path 1)
    if [[ "$ENCRYPT" == yes ]]; then
        LUKS_PARTITION=$(partition_path 2)
        [[ -b "$ESP" && -b "$LUKS_PARTITION" ]] || die "Could not locate the new partitions."
        create_encrypted_volumes
    else
        ROOT=$(partition_path 2)
        HOME_PARTITION=$(partition_path 3)
    fi
    [[ -b "$ESP" && -b "$ROOT" && -b "$HOME_PARTITION" ]] || \
        die "Could not locate the new partitions."

    mkfs.fat -F 32 -n EFI "$ESP"
    mkfs.ext4 -F -L Artix "$ROOT"
    mkfs.ext4 -F -L Home "$HOME_PARTITION"
}

mount_filesystems() {
    mount "$ROOT" "$TARGET"
    MOUNTED=true
    mkdir -p "$TARGET/boot"
    mount "$ESP" "$TARGET/boot"
    mkdir -p "$TARGET/home"
    mount "$HOME_PARTITION" "$TARGET/home"
}

install_base_system() {
    local -a encryption_packages=()
    [[ "$ENCRYPT" != yes ]] || encryption_packages=(cryptsetup lvm2)
    basestrap "$TARGET" \
        base binutils fakeroot gcc make patch pkgconf which dinit seatd-dinit turnstile dbus-dinit \
        linux "${FIRMWARE_PACKAGES[@]}" "$MICROCODE_PACKAGE" \
        efibootmgr egummiboot git "$NETWORK_SERVICE-dinit" sudo zsh \
        "${encryption_packages[@]}"
    enable_pacman_parallel_downloads "$TARGET/etc/pacman.conf"
    fstabgen -U "$TARGET" > "$TARGET/etc/fstab"
}

# Unlock the container and activate its volumes from the initramfs.
configure_encryption_hooks() {
    local config="$TARGET/etc/mkinitcpio.conf"

    # Placing keyboard before autodetect includes drivers for every keyboard, not
    # just the one attached now; otherwise the passphrase could be impossible to type.
    sed -Ei '/^HOOKS=/ {
        s/ keyboard\>//
        s/\<autodetect\>/keyboard autodetect/
        s/\<filesystems\>/encrypt lvm2 filesystems/
    }' "$config"
    grep -Eq '^HOOKS=\(.*\<keyboard autodetect\>.*\<block\>.*\<encrypt lvm2 filesystems\>' "$config" || \
        die "Could not add the encryption hooks to $config."
}

# The UKI embeds this file; edit it and run mkinitcpio -P to change parameters.
write_kernel_command_line() {
    local root_uuid luks_uuid kernel_parameters

    root_uuid=$(blkid -s UUID -o value "$ROOT")
    [[ -n "$root_uuid" ]] || die "Could not read the root filesystem UUID."
    kernel_parameters="root=UUID=$root_uuid ${KERNEL_PARAMETERS[*]}"
    if [[ "$ENCRYPT" == yes ]]; then
        luks_uuid=$(blkid -s UUID -o value "$LUKS_PARTITION")
        [[ -n "$luks_uuid" ]] || die "Could not read the LUKS container UUID."
        kernel_parameters="cryptdevice=UUID=$luks_uuid:$CRYPT_NAME $kernel_parameters"
    fi
    mkdir -p "$TARGET/etc/kernel"
    printf '%s\n' "$kernel_parameters" > "$TARGET/etc/kernel/cmdline"
}

# Replace the separate initramfs with a UKI, here and on every kernel update.
# mkinitcpio assembles it with objcopy and the stub from egummiboot.
build_unified_kernel_image() {
    local preset="$TARGET/etc/mkinitcpio.d/linux.preset"

    write_kernel_command_line
    if [[ "$ENCRYPT" == yes ]]; then
        configure_encryption_hooks
    fi

    [[ -f "$preset" ]] || die "Missing mkinitcpio preset: $preset"
    sed -Ei "s|^default_image=.*|#&\ndefault_uki=\"/boot/$UKI_PATH\"|" "$preset"
    grep -Fxq "default_uki=\"/boot/$UKI_PATH\"" "$preset" || \
        die "Could not enable the unified kernel image in $preset."

    mkdir -p "$TARGET/boot/${UKI_PATH%/*}"
    artix-chroot "$TARGET" mkinitcpio -P
    [[ -s "$TARGET/boot/$UKI_PATH" ]] || die "The unified kernel image was not created."
    rm -f "$TARGET/boot/initramfs-linux.img"
}

configure_system() {
    ln -sf "/usr/share/zoneinfo/$TIMEZONE" "$TARGET/etc/localtime"
    artix-chroot "$TARGET" hwclock --systohc

    sed -i "s/^#${LOCALE} UTF-8/${LOCALE} UTF-8/" "$TARGET/etc/locale.gen"
    artix-chroot "$TARGET" locale-gen
    echo "LANG=$LOCALE" > "$TARGET/etc/locale.conf"
    echo "$HOSTNAME" > "$TARGET/etc/hostname"
    echo "$NETWORK_MODE" > "$TARGET$NETWORK_CONFIG"
    cat > "$TARGET/etc/hosts" <<EOF
127.0.0.1 localhost
::1       localhost
127.0.1.1 $HOSTNAME.localdomain $HOSTNAME
EOF

    artix-chroot "$TARGET" useradd -m -G wheel -s /bin/zsh "$USERNAME"
    echo "Set the root password:"
    artix-chroot "$TARGET" passwd
    echo "Set the password for $USERNAME:"
    artix-chroot "$TARGET" passwd "$USERNAME"

    install -d -m 0750 "$TARGET/etc/sudoers.d"
    echo '%wheel ALL=(ALL:ALL) ALL' > "$TARGET/etc/sudoers.d/wheel"
    chmod 0440 "$TARGET/etc/sudoers.d/wheel"
    artix-chroot "$TARGET" visudo -cf /etc/sudoers.d/wheel
}

install_dotfiles_and_yay() {
    artix-chroot "$TARGET" runuser -u "$USERNAME" -- \
        git clone "$REPOSITORY" "/home/$USERNAME/dotfiles"

    if [[ "$NETWORK_MODE" == wifi ]]; then
        install -Dm0644 \
            "$TARGET/home/$USERNAME/dotfiles/etc/iwd/main.conf" \
            "$TARGET/etc/iwd/main.conf"
    fi

    echo '%wheel ALL=(ALL:ALL) NOPASSWD: ALL' > "$TARGET/etc/sudoers.d/bootstrap"
    chmod 0440 "$TARGET/etc/sudoers.d/bootstrap"
    artix-chroot "$TARGET" runuser -u "$USERNAME" -- \
        bash -c 'git clone https://aur.archlinux.org/yay.git /tmp/yay && cd /tmp/yay && makepkg -si --noconfirm'
    rm -f "$TARGET/etc/sudoers.d/bootstrap"
}

enable_boot_services() {
    local output status
    if output=$(artix-chroot "$TARGET" env LC_ALL=C dinitctl --offline enable "$NETWORK_SERVICE" 2>&1); then
        printf '%s\n' "$output"
    else
        status=$?
        printf '%s\n' "$output" >&2
        [[ "$output" == 'dinitctl: service already enabled.' ]] || return "$status"
    fi
}

install_resolver() {
    # Run after all chroot calls, which may temporarily replace resolv.conf.
    cp --remove-destination -- \
        "$TARGET/home/$USERNAME/dotfiles/etc/resolv.conf" \
        "$TARGET/etc/resolv.conf"
    chmod 0644 "$TARGET/etc/resolv.conf"
}

create_efi_entry() {
    # The firmware expects backslashes and a path relative to the ESP.
    efibootmgr \
        --create \
        --disk "$DISK" \
        --part 1 \
        --label "Artix Linux" \
        --loader "\\${UKI_PATH//\//\\}"
    efibootmgr --verbose
}

main() {
    trap cleanup EXIT
    print_readonly_variables
    step "Checking invocation and live environment"
    check_invocation
    step "Installing live-environment prerequisites"
    install_prerequisites
    step "Checking installation prerequisites"
    check_prerequisites
    step "Selecting the hostname"
    prompt_hostname
    step "Selecting partition sizes"
    prompt_partition_sizes
    step "Selecting disk encryption"
    prompt_encryption
    step "Selecting the network connection"
    prompt_network_mode
    step "Selecting firmware packages"
    prompt_firmware_packages
    step "Confirming target disk erasure"
    confirm_disk_erasure
    step "Partitioning and formatting $DISK"
    partition_disk
    step "Mounting target filesystems"
    mount_filesystems
    step "Installing the Artix base system"
    install_base_system
    step "Building the unified kernel image"
    build_unified_kernel_image
    step "Configuring the installed system"
    configure_system
    step "Installing dotfiles and yay"
    install_dotfiles_and_yay
    step "Enabling first-boot dinit services"
    enable_boot_services
    step "Creating the UEFI boot entry"
    create_efi_entry
    step "Installing DNS configuration for first boot"
    install_resolver

    echo
    ui_summary "Artix is installed and boots a unified kernel image directly." \
        "Hostname: $HOSTNAME" "Network: $NETWORK_MODE" "Encryption: $ENCRYPT" \
        "Firmware: ${FIRMWARE_PACKAGES[*]}"
    echo "After rebooting, connect to the network and run:"
    echo "  /home/$USERNAME/dotfiles/setup.sh"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    main "$@"
fi
