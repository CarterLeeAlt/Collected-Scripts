#!/usr/bin/env bash
# License: GPL
# Based on InstallNET by MoeClub.org, with contributions by 秋水逸冰, VPS收割者,
# airium, 王煎饼, nat.ee, Bohan Yang and Leitbogioro.

# Defaults and runtime state
INSTALLNET_ENTRY=installnet-reinstall
TEMP_SWAP=/swapspace.reinstall
WORK_DIR= TRANSACTION_DIR= TRANSACTION_DEST= TRANSACTION_CHANGED=0
SWAP_OWNED=0
HTTP_FLAGS=(--globoff --fail --location --proto '=http,https' --proto-redir '=http,https')
HTTPS_FLAGS=(--globoff --fail --location --proto '=https' --proto-redir '=https')
DEBIAN_EFI_MB=538
DEBIAN_BIOSGRUB_MB=2
DEBIAN_BOOT_MB=1024
DEBIAN_PV_MIN_MB=1024
DEBIAN_ROOT_MIN_MB=3000
DEBIAN_ALIGN_MB=64

reset_options() {
    TARGET_OS= TARGET_CODENAME= TARGET_VER_MAJOR= TARGET_VER_FULL= TARGET_ARCH=
    IMAGE_URL= IMAGE_TYPE= MIRROR= REGION= FIRMWARE=0 CLOUD_KERNEL=
    NETWORK_STACK=auto NETWORK_MODE=auto ADAPTER= UNITE=0 HOTPLUG=1 ENABLE_IPV6=1
    IP4_ADDRESS= IP4_MASK= IP4_GATEWAY= IP4_DNS= IP6_ADDRESS= IP6_MASK= IP6_GATEWAY= IP6_DNS= SET_DNS=0
    DISK_REQUEST= RAID= SWAP_MB=0 PARTITION= FILESYSTEM=
    PASSWORD= SSH_KEY= SSH_PORT= HOST_NAME= TIME_ZONE= CONSOLE= FIRSTBOOT_COMMAND=
    BBR=0 FAIL2BAN= MOTD=0 LOADER=0 AUTO_CONFIG=1 MEM_CHECK=1 HELP=0
    MODE4=off MODE6=off RA6=0 ONLINK4=0 ONLINK6=0 GATEWAY4= GATEWAY6= DNS4= DNS6=
    DIRECT_ROUTE4=0 DIRECT_ROUTE6=0
    ADDRESSES4=() ADDRESSES6=() EXTRA4=() EXTRA6=() TARGET_DISKS=() DISK_SECTORS=() DISK_WWIDS=()
    TARGET_IFACE= BOOT_IFACE= MAC_ADDRESS= BOOT_ARGS= ROOT_PASS_HASH= GENERATED_PASSWORD=
    SSH_PASSWORD=no APT_URI= SECURITY_URI= MIRROR_SELECTED= ALPINE_MAIN= MODLOOP_URL= ALPINE_MODLOOP_SHA256=
    UBU_IMAGE_HASH= UBU_MIRRORS=
    EFI=0 VIRTUALIZATION=none MEM_MB=0 SWAP_TOTAL_MB=0
}

# Logging and presentation
log() { printf '[%s] %s\n' "$1" "$2"; }
stage() { printf '\n[%s/7] %s\n' "$1" "$2"; }
summary_row() { printf '  %-22s %s\n' "$1" "$2"; }
fail() { log FAIL "$*" >&2; return 1; }
die() { log FAIL "$*" >&2; exit 1; }

usage() {
    cat <<'HELP'
InstallNET — prepare a Debian/Ubuntu reinstall or write a raw disk image
Usage: bash DD-InstallNET-DebianUbuntu.sh [options]

Target (choose one, default Debian 13):
  -debian, --debian [11|12|13|bullseye|bookworm|trixie]
  -ubuntu, --ubuntu [20|20.04|focal|22|22.04|jammy|24|24.04|noble]
  -dd, --image URL                 Raw disk image (.gz, .xz, .img or .raw)
  -filetype, --filetype gz|xz|raw|img   Override custom image format
  -architecture, --arch amd64|arm64   Defaults to the host architecture
  -mirror, --mirror URL           Preferred Debian or Ubuntu cloud mirror
  --cn | --global                 Override automatic mirror region selection
  -firmware, --firmware           Include Debian installer firmware
  --cloudkernel 0|1               Debian standard or cloud kernel override

Network:
  --networkstack auto|ipv4|ipv6|dual   Address families to configure
  --network auto|dhcp|static      Automatic detection or address method override
  --adapter IFACE                  Host interface to use for both families
  --ip-addr IPv4 --ip-mask PREFIX|NETMASK --ip-gate IPv4 --ip-dns "IP ..."
  --ip6-addr IPv6 --ip6-mask PREFIX --ip6-gate IPv6 --ip6-dns "IP ..."
  --netdevice-unite               Use legacy Ethernet naming on the target
  --autoplugadapter 0|1           Start the configured interface at boot or on hotplug
  --setipv6 0|1                   Disable or enable IPv6 in the target
  --setdns                        Prefer the specified or region-default DNS servers

Storage:
  -setdisk, --disk DEV|all         Whole target disk, or all Debian disks (LVM without RAID)
  -raid, --raid 0|1|5|6|10        Debian software RAID (requires --disk all)
  -swap, -virtualmemory, -virtualram, --swap MB   Target swap size in whole MB
  -partition, --partition mbr|gpt Debian partition table (UEFI requires GPT)
  -filesystem, --filesystem ext4|xfs   Debian root filesystem

Target configuration:
  -pwd, -password, --password PASS   Set the root password
  --ssh-key KEY_OR_FILE           Authorize one OpenSSH public key
  -port, --port 1-65535            Set the SSH port
  -hostname, --hostname NAME     Set the target hostname
  -timezone, --timezone TZ       Override timezone (default: IPv4 GeoIP, fallback Asia/Singapore)
  -console, --console TTY        Select the console (e.g. ttyS0,115200n8)
  -cmd, --cmd COMMAND             Run a shell command once on first boot
  --bbr                           Enable BBR congestion control
  --fail2ban 0|1                  Disable or enable Fail2ban
  --motd                          Install the inline login banner

Operation:
  --loader                        Export only vmlinuz and initrd.img to $HOME/loader
  --allbymyself                   Debian interactive installation without preseed
  --nomemcheck                    Skip the installer memory threshold check
  -h, --help                      Show this help

Normal mode stages a one-time GRUB boot without rebooting the host. The next
boot overwrites the selected disks. Custom images keep their own OS settings.
Loader users must supply the kernel arguments shown at the end of the run.
For a password or command beginning with '-', use --password=VALUE or --cmd=VALUE.
HELP
}

# CLI parsing and validation
normalize_target() {
    TARGET_OS=$1
    TARGET_CODENAME= TARGET_VER_MAJOR= TARGET_VER_FULL=
    case "$1:${2:-}" in
        debian:11|debian:bullseye) TARGET_CODENAME=bullseye TARGET_VER_MAJOR=11 TARGET_VER_FULL=11 ;;
        debian:12|debian:bookworm) TARGET_CODENAME=bookworm TARGET_VER_MAJOR=12 TARGET_VER_FULL=12 ;;
        debian:|debian:13|debian:trixie) TARGET_CODENAME=trixie TARGET_VER_MAJOR=13 TARGET_VER_FULL=13 ;;
        ubuntu:20|ubuntu:20.04|ubuntu:focal) TARGET_CODENAME=focal TARGET_VER_MAJOR=20 TARGET_VER_FULL=20.04 ;;
        ubuntu:22|ubuntu:22.04|ubuntu:jammy) TARGET_CODENAME=jammy TARGET_VER_MAJOR=22 TARGET_VER_FULL=22.04 ;;
        ubuntu:|ubuntu:24|ubuntu:24.04|ubuntu:noble) TARGET_CODENAME=noble TARGET_VER_MAJOR=24 TARGET_VER_FULL=24.04 ;;
        dd:) ;;
        *) fail "Unsupported target/version: $1 ${2:-}"; return 1 ;;
    esac
}

http_url_valid() {
    local pattern='^https?://([[:alnum:].-]+|\[[[:xdigit:]:.]+\])(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]\\]*)?$'
    [[ $1 =~ $pattern ]]
}

validate_dd_url() {
    local url=$1 format=${2:-} path
    http_url_valid "$url" || { fail 'Image URL must be an HTTP(S) URL without embedded credentials.'; return 1; }
    path=${url%%[?#]*}
    if [[ -z $format ]]; then
        case ${path,,} in
            *.gz) format=gz ;; *.xz) format=xz ;; *.img|*.raw) format=raw ;;
            *) fail 'Unknown image suffix. Use --filetype gz, xz, raw or img.'; return 1 ;;
        esac
    fi
    case $format in
        gz|xz|raw) printf '%s\n' "$format" ;;
        img) printf '%s\n' raw ;;
        *) fail 'Invalid --filetype. Use gz, xz, raw or img.'; return 1 ;;
    esac
}

integer_in_range() {
    [[ $1 =~ ^[0-9]{1,9}$ ]] && (( 10#$1 >= $2 && 10#$1 <= $3 ))
}

valid_timezone() {
    [[ $1 =~ ^[A-Za-z0-9_+.-]+(/[A-Za-z0-9_+.-]+)*$ && /$1/ != */../* && /$1/ != */./* && -f /usr/share/zoneinfo/$1 ]] || return 1
    [[ $(head -c 4 "/usr/share/zoneinfo/$1" 2>/dev/null | tr -d '\0') == TZif ]]
}

valid_hostname() {
    [[ ${#1} -le 63 && $1 =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]]
}

parse_cli() {
    reset_options
    local option field version explicit_target= value key_pattern attached
    while (( $# )); do
        option=$1
        shift
        field= attached=
        case $option in
            --password=*|--cmd=*) attached=${option#*=}; option=${option%%=*} ;;
        esac
        case $option in
            -h|--help) HELP=1; return 0 ;;
            -debian|-Debian|--debian|-ubuntu|-Ubuntu|--ubuntu|-dd|--image)
                [[ -z $explicit_target ]] || { fail 'Specify exactly one target: --debian, --ubuntu or --image.'; return 1; }
                explicit_target=1
                if [[ $option == -dd || $option == --image ]]; then
                    normalize_target dd
                    field=IMAGE_URL
                else
                    version=
                    if (( $# )) && [[ $1 != -* ]]; then version=$1; shift; fi
                    value=${option##*-}
                    normalize_target "${value,,}" "$version" || return 1
                fi ;;
            -architecture|--arch) field=TARGET_ARCH ;;
            -mirror|--mirror) field=MIRROR ;;
            --cn|--global)
                [[ -z $REGION || $REGION == "${option#--}" ]] || { fail '--cn and --global are mutually exclusive.'; return 1; }
                REGION=${option#--} ;;
            -firmware|--firmware) FIRMWARE=1 ;;
            -filetype|--filetype) field=IMAGE_TYPE ;;
            --cloudkernel) field=CLOUD_KERNEL ;;
            --networkstack) field=NETWORK_STACK ;;
            --network) field=NETWORK_MODE ;;
            --adapter) field=ADAPTER ;;
            --ip-addr) field=IP4_ADDRESS ;; --ip-mask) field=IP4_MASK ;;
            --ip-gate) field=IP4_GATEWAY ;; --ip-dns) field=IP4_DNS ;;
            --ip6-addr) field=IP6_ADDRESS ;; --ip6-mask) field=IP6_MASK ;;
            --ip6-gate) field=IP6_GATEWAY ;; --ip6-dns) field=IP6_DNS ;;
            --netdevice-unite) UNITE=1 ;;
            --autoplugadapter) field=HOTPLUG ;;
            --setipv6) field=ENABLE_IPV6 ;;
            --setdns) SET_DNS=1 ;;
            -setdisk|--disk) field=DISK_REQUEST ;;
            -raid|--raid) field=RAID ;;
            -swap|-virtualmemory|-virtualram|--swap) field=SWAP_MB ;;
            -partition|--partition) field=PARTITION ;;
            -filesystem|--filesystem) field=FILESYSTEM ;;
            -pwd|-password|--password) field=PASSWORD ;;
            --ssh-key) field=SSH_KEY ;;
            -port|--port) field=SSH_PORT ;;
            -hostname|--hostname) field=HOST_NAME ;;
            -timezone|--timezone) field=TIME_ZONE ;;
            -console|--console) field=CONSOLE ;;
            -cmd|--cmd) field=FIRSTBOOT_COMMAND ;;
            --bbr) BBR=1 ;;
            --fail2ban) field=FAIL2BAN ;;
            --motd) MOTD=1 ;;
            --loader) LOADER=1 ;;
            --allbymyself) AUTO_CONFIG=0 ;;
            --nomemcheck) MEM_CHECK=0 ;;
            *) fail "Unknown option: $option (see --help)."; return 1 ;;
        esac
        if [[ -n $field ]]; then
            if [[ -n $attached ]]; then
                printf -v "$field" '%s' "$attached"
            else
                (( $# )) && [[ -n $1 && $1 != -* ]] || { fail "Missing value for $option."; return 1; }
                printf -v "$field" '%s' "$1"
                shift
            fi
        fi
    done
    [[ -n $TARGET_OS ]] || normalize_target debian
    if [[ $TARGET_OS != debian ]]; then
        [[ -z $RAID && $FIRMWARE == 0 && -z $CLOUD_KERNEL && $AUTO_CONFIG == 1 && -z $PARTITION && -z $FILESYSTEM ]] || {
            fail 'RAID, firmware, cloud kernel, custom partitioning and interactive installation are Debian-only.'; return 1;
        }
        [[ $DISK_REQUEST != all ]] || { fail 'An image installation requires exactly one target disk.'; return 1; }
    fi
    if [[ $TARGET_OS == dd ]]; then
        IMAGE_TYPE=$(validate_dd_url "$IMAGE_URL" "$IMAGE_TYPE") || return 1
        [[ -z $MIRROR && -z $PASSWORD && -z $SSH_KEY && -z $SSH_PORT && -z $HOST_NAME && -z $TIME_ZONE &&
           -z $FIRSTBOOT_COMMAND && $SWAP_MB == 0 && $BBR == 0 && $MOTD == 0 && -z $FAIL2BAN ]] || {
            fail 'Custom images keep their own system settings. Remove target configuration options.'; return 1;
        }
    else
        [[ -z $IMAGE_TYPE ]] || { fail '--filetype requires --image.'; return 1; }
    fi
    [[ -z $TARGET_ARCH || $TARGET_ARCH == amd64 || $TARGET_ARCH == arm64 ]] || { fail 'Architecture must be amd64 or arm64.'; return 1; }
    [[ -z $MIRROR || ( $MIRROR != *[?#]* && $MIRROR =~ ^https?://[A-Za-z0-9.:-]+(/[A-Za-z0-9_./~%+-]*)?$ ) ]] || { fail 'Invalid mirror base URL.'; return 1; }
    while [[ $MIRROR == */ ]]; do MIRROR=${MIRROR%/}; done
    [[ $NETWORK_STACK =~ ^(auto|ipv4|ipv6|dual)$ && $NETWORK_MODE =~ ^(auto|dhcp|static)$ ]] || { fail 'Invalid --networkstack or --network value.'; return 1; }
    [[ -z $ADAPTER || $ADAPTER =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,14}$ ]] || { fail 'Invalid interface name.'; return 1; }
    for value in "$HOTPLUG" "$ENABLE_IPV6" "${CLOUD_KERNEL:-0}" "${FAIL2BAN:-0}"; do
        [[ $value == 0 || $value == 1 ]] || { fail 'Boolean options with a value require 0 or 1.'; return 1; }
    done
    [[ -z $RAID || $RAID =~ ^(0|1|5|6|10)$ ]] || { fail 'RAID level must be 0, 1, 5, 6 or 10.'; return 1; }
    [[ -z $RAID || $DISK_REQUEST == all ]] || { fail 'RAID requires --disk all to explicitly authorize overwriting all writable disks.'; return 1; }
    [[ -z $DISK_REQUEST || $DISK_REQUEST =~ ^(/dev/)?[a-zA-Z][a-zA-Z0-9_-]*$ ]] || { fail 'Use a whole disk name, /dev/name, or all.'; return 1; }
    integer_in_range "$SWAP_MB" 0 999999999 || { fail 'Swap size must be a non-negative integer in MB (e.g. 512).'; return 1; }
    SWAP_MB=$((10#$SWAP_MB))
    [[ -z $PARTITION || $PARTITION =~ ^(mbr|gpt)$ ]] || { fail 'Partition table must be mbr or gpt.'; return 1; }
    [[ -z $FILESYSTEM || $FILESYSTEM =~ ^(ext4|xfs)$ ]] || { fail 'Filesystem must be ext4 or xfs.'; return 1; }
    if [[ -n $SSH_PORT ]]; then
        integer_in_range "$SSH_PORT" 1 65535 || { fail 'SSH port must be an integer from 1 to 65535.'; return 1; }
        SSH_PORT=$((10#$SSH_PORT))
    fi
    [[ -z $HOST_NAME ]] || valid_hostname "$HOST_NAME" || { fail 'Use a hostname of up to 63 letters, digits and hyphens.'; return 1; }
    [[ -z $TIME_ZONE ]] || valid_timezone "$TIME_ZONE" || { fail 'Timezone must name a file under /usr/share/zoneinfo.'; return 1; }
    [[ -z $CONSOLE || $CONSOLE =~ ^tty[A-Za-z0-9]+(,[0-9]+([neo][5678](r)?)?)?$ ]] || { fail 'Invalid console. Use a tty device such as ttyS0,115200n8.'; return 1; }
    [[ $PASSWORD != *[$'\r\n']* && ${#PASSWORD} -le 256 ]] || { fail 'Password must be a single line of at most 256 characters.'; return 1; }
    if [[ -n $SSH_KEY ]]; then
        if [[ -f $SSH_KEY ]]; then SSH_KEY=$(<"$SSH_KEY"); fi
        SSH_KEY=${SSH_KEY%$'\r'}
        key_pattern='^(ssh-(ed25519|rsa|dss)|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:blank:]]+[A-Za-z0-9+/]+={0,2}([[:blank:]]+.*)?$'
        [[ ! $SSH_KEY =~ [[:cntrl:]] && $SSH_KEY =~ $key_pattern ]] || { fail 'Provide one OpenSSH public key or a file containing one key.'; return 1; }
    fi
    validate_network_options
}

# Host checks, dependency installation and credentials
check_host() {
    [[ $EUID == 0 ]] || die 'Run InstallNET as root on a Debian or Ubuntu host.'
    [[ -r /etc/os-release ]] || die 'Cannot identify the host without /etc/os-release.'
    local ID= ID_LIKE= vendor= minimum=384 value
    # shellcheck disable=SC1091
    . /etc/os-release
    case "${ID:-}" in
        debian|ubuntu) log ' OK ' "Supported host: $ID" ;;
        *) die "Unsupported host: ${ID:-unknown}. A Debian or Ubuntu host is required." ;;
    esac
    case $(uname -m) in
        x86_64) HOST_ARCH=amd64 ;; aarch64) HOST_ARCH=arm64 ;;
        *) die 'Host architecture must be amd64 or arm64.' ;;
    esac
    TARGET_ARCH=${TARGET_ARCH:-$HOST_ARCH}
    if [[ $TARGET_ARCH != "$HOST_ARCH" ]]; then
        [[ $LOADER == 1 ]] || die 'Normal boot requires the target and host architectures to match.'
        [[ $AUTO_CONFIG == 0 ]] || die 'Cross-architecture loader export requires --allbymyself.'
    fi
    if command -v systemd-detect-virt >/dev/null; then
        VIRTUALIZATION=$(systemd-detect-virt) || VIRTUALIZATION=none
    fi
    if [[ -r /sys/class/dmi/id/sys_vendor ]]; then vendor=$(</sys/class/dmi/id/sys_vendor); fi
    case "$VIRTUALIZATION" in
        lxc|lxc-libvirt|openvz|docker|podman|systemd-nspawn|container-other|wsl)
            die "Cannot replace the boot disk from a $VIRTUALIZATION container." ;;
    esac
    [[ ! -d /proc/vz || -d /proc/bc ]] || die 'OpenVZ containers cannot boot a replacement kernel.'
    if [[ $VIRTUALIZATION == none && ${vendor,,} == *vmware* ]]; then VIRTUALIZATION=vmware; fi
    if [[ -d /sys/firmware/efi/efivars ]]; then EFI=1; fi
    read -r MEM_MB SWAP_TOTAL_MB < <(awk '/^MemTotal:/{m=int($2/1024)} /^SwapTotal:/{s=int($2/1024)} END{print m+0,s+0}' /proc/meminfo)
    if [[ $TARGET_OS == ubuntu ]]; then minimum=1024; fi
    if [[ $MEM_CHECK == 1 ]]; then
        (( MEM_MB >= minimum )) || die "Installer needs at least $minimum MiB RAM (detected $MEM_MB MiB)."
        if [[ $TARGET_OS == ubuntu ]] && (( MEM_MB < 1280 )); then
            log WARN 'Ubuntu image staging may run out of RAM below 1280 MiB.'
        fi
    fi
    if [[ -z $FAIL2BAN ]]; then
        FAIL2BAN=0
        if (( MEM_MB > 2028 )); then FAIL2BAN=1; fi
    fi
    if [[ -z $SSH_PORT ]] && command -v sshd >/dev/null; then
        local ssh_config current_port
        if ssh_config=$(sshd -T 2>/dev/null); then
            current_port=$(awk '$1=="port" {print $2; exit}' <<< "$ssh_config")
            if integer_in_range "$current_port" 1 65535; then SSH_PORT=$current_port; fi
        fi
    fi
    SSH_PORT=${SSH_PORT:-22}
    if [[ -z $HOST_NAME ]]; then
        local current_host=
        current_host=$(hostname -s 2>/dev/null || cat /etc/hostname 2>/dev/null || true)
        current_host=${current_host%%.*}
        if [[ -n $current_host && ${current_host,,} != localhost && ${current_host,,} != localdomain ]] && valid_hostname "$current_host"; then
            HOST_NAME=$current_host
        else
            HOST_NAME=$TARGET_OS
        fi
    fi
    FILESYSTEM=${FILESYSTEM:-ext4}
    if [[ -z $CLOUD_KERNEL ]]; then
        CLOUD_KERNEL=0
        case $VIRTUALIZATION in
            none|vmware|oracle) ;;
            *) if [[ -z $RAID ]]; then CLOUD_KERNEL=1; fi ;;
        esac
    fi
    for value in kexec-tools kdump-tools; do
        if [[ $(dpkg-query -W -f='${db:Status-Status}' "$value" 2>/dev/null || true) == installed ]]; then
            log WARN "$value is installed. Use a full reboot through firmware and GRUB."
        fi
    done
    log INFO "Architecture: $HOST_ARCH -> $TARGET_ARCH; virtualization: $VIRTUALIZATION; RAM: $MEM_MB MiB"
}

install_dependencies() {
    local -a checks=(curl:curl cpio:cpio gzip:gzip flock:util-linux find:findutils awk:mawk sed:sed grep:grep sha256sum:coreutils)
    local -A missing=()
    local dependency
    if [[ $TARGET_OS == debian && $AUTO_CONFIG == 1 ]]; then checks+=(xz:xz-utils); fi
    if [[ ! ( $AUTO_CONFIG == 0 && $LOADER == 1 ) ]]; then checks+=(ip:iproute2); fi
    if [[ $AUTO_CONFIG == 1 ]]; then checks+=(lsblk:util-linux findmnt:util-linux); fi
    if [[ $TARGET_OS != dd && $AUTO_CONFIG == 1 ]]; then checks+=(openssl:openssl); fi
    if [[ -n $SSH_KEY ]]; then checks+=(ssh-keygen:openssh-client); fi
    if [[ $LOADER == 0 ]] && (( MEM_MB < 768 && SWAP_TOTAL_MB < 512 )); then
        checks+=(swapon:util-linux swapoff:util-linux mkswap:util-linux blkid:util-linux)
    fi
    for dependency in "${checks[@]}"; do
        if ! command -v "${dependency%:*}" >/dev/null; then missing[${dependency#*:}]=1; fi
    done
    if [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then missing[ca-certificates]=1; fi
    if (( ${#missing[@]} )); then
        if [[ $LOADER == 1 ]]; then
            die "Missing host dependencies: ${!missing[*]}. Install them manually with: apt-get update && apt-get install --no-install-recommends ${!missing[*]}"
        fi
        log INFO "Installing missing dependencies: ${!missing[*]}"
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${!missing[@]}"
    fi
    log ' OK ' 'Required host tools are available.'
}

ensure_temp_swap() {
    [[ $LOADER == 0 ]] && (( MEM_MB < 768 && SWAP_TOTAL_MB < 512 )) || return 0
    if [[ -e $TEMP_SWAP || -L $TEMP_SWAP ]]; then
        [[ ! -L $TEMP_SWAP && -f $TEMP_SWAP && $(stat -c '%u:%h' "$TEMP_SWAP") == 0:1 &&
           $(blkid -p -s LABEL -o value "$TEMP_SWAP" 2>/dev/null || true) == installnet ]] ||
            die "Existing $TEMP_SWAP is not an InstallNET swap file."
        if awk -v path="$TEMP_SWAP" '$1==path{found=1} END{exit !found}' /proc/swaps; then swapoff "$TEMP_SWAP"; fi
    else
        (set -o noclobber; : > "$TEMP_SWAP") || die "Cannot reserve $TEMP_SWAP."
    fi
    SWAP_OWNED=1
    dd if=/dev/zero of="$TEMP_SWAP" bs=1M count=512 status=none
    mkswap -L installnet "$TEMP_SWAP" >/dev/null
    swapon "$TEMP_SWAP"
    log ' OK ' "Enabled temporary swap at $TEMP_SWAP (512 MiB)."
}

hash_password() { printf '%s\n' "$1" | openssl passwd -6 -stdin; }

prepare_credentials() {
    [[ $TARGET_OS != dd && $AUTO_CONFIG == 1 ]] || return 0
    if [[ -n $SSH_KEY ]]; then
        printf '%s\n' "$SSH_KEY" > "$WORK_DIR/ssh.pub"
        ssh-keygen -l -f "$WORK_DIR/ssh.pub" >/dev/null || die 'OpenSSH could not read the public key.'
    fi
    if [[ -z $PASSWORD && -n $SSH_KEY ]]; then
        ROOT_PASS_HASH='!'
    else
        if [[ -z $PASSWORD ]]; then
            local random_text
            while :; do
                random_text=$(openssl rand -base64 24)
                random_text=${random_text//[!A-Za-z0-9]/}
                PASSWORD=${random_text:0:16}
                if [[ ${#PASSWORD} == 16 && $PASSWORD =~ [A-Z] && $PASSWORD =~ [a-z] && $PASSWORD =~ [0-9] ]]; then break; fi
            done
            GENERATED_PASSWORD=$PASSWORD
        fi
        ROOT_PASS_HASH=$(hash_password "$PASSWORD")
        [[ $ROOT_PASS_HASH == '$6$'* ]] || die 'Could not generate a SHA-512 password hash.'
        SSH_PASSWORD=yes
    fi
    PASSWORD=
}

# Aliyun agent cleanup is intentionally limited to the vendor's known footprint.
remove_aliyun_agents() {
    local unit process path pid executable found=0
    local -a paths=(/usr/local/aegis /usr/local/share/aliyun-assist /usr/local/share/assist-daemon
        /usr/local/cloudmonitor /usr/sbin/aliyun-service /usr/sbin/aliyun_installer
        /etc/aliyun-util /etc/init.d/aegis /etc/init.d/aliyun-service
        /etc/systemd/system/aegis.service /etc/systemd/system/aliyun.service
        /etc/systemd/system/aliyun.service.d /etc/systemd/system/aliyun-util.service
        /etc/systemd/system/aliyun-service.service /etc/systemd/system/aliyun-assist.service
        /etc/systemd/system/assist-daemon.service /etc/systemd/system/agentwatch.service)
    if command -v systemctl >/dev/null; then
        for unit in aegis.service aliyun.service aliyun-util.service aliyun-service.service \
            aliyun-assist.service assist-daemon.service agentwatch.service ecs_mq.service; do
            if [[ $(systemctl show -p LoadState --value "$unit" 2>/dev/null || true) == loaded ]]; then
                found=1
                if systemctl disable --now "$unit"; then log ' OK ' "Disabled $unit."; else log WARN "Could not disable $unit."; fi
            fi
        done
    fi
    if command -v pgrep >/dev/null; then
        for process in AliYunDun AliYunDunMonitor AliYunDunUpdate AliHids aegis_cli aegis_update \
            aegis_quartz aliyun-service aliyun-assist assist_daemon assist-daemon; do
            while IFS= read -r pid; do
                executable=$(readlink "/proc/$pid/exe" 2>/dev/null) || continue
                case $executable in
                    /usr/local/aegis/*|/usr/local/share/aliyun-assist/*|/usr/local/share/assist-daemon/*|/usr/sbin/aliyun-service)
                        found=1
                        if kill -TERM "$pid" 2>/dev/null; then log ' OK ' "Stopped $process ($pid)."; fi ;;
                esac
            done < <(pgrep -x "$process" || true)
        done
    fi
    if [[ -d /usr/local/aegis/aegis_debug ]] && command -v mountpoint >/dev/null && mountpoint -q /usr/local/aegis/aegis_debug; then
        found=1
        umount /usr/local/aegis/aegis_debug 2>/dev/null || log WARN 'Could not unmount /usr/local/aegis/aegis_debug.'
    fi
    for path in "${paths[@]}"; do
        if [[ -e $path || -L $path ]]; then
            found=1
            if rm -rf --one-file-system -- "$path"; then log ' OK ' "Removed $path."; else log WARN "Could not remove $path."; fi
        fi
    done
    if [[ $found == 0 ]]; then log INFO 'No Aliyun host agents detected.'; fi
}

# Network stack, addresses and routes
ipv4_to_int() {
    local a b c d
    ipv4_valid "$1" || return 1
    IFS=. read -r a b c d <<< "$1"
    printf '%u\n' "$(( (10#$a << 24) | (10#$b << 16) | (10#$c << 8) | 10#$d ))"
}

prefix_to_ipv4_mask() {
    integer_in_range "$1" 1 32 || return 1
    local mask=$(( (0xffffffff << (32 - 10#$1)) & 0xffffffff ))
    printf '%d.%d.%d.%d\n' "$((mask >> 24))" "$((mask >> 16 & 255))" "$((mask >> 8 & 255))" "$((mask & 255))"
}

ipv4_prefix() {
    if integer_in_range "$1" 1 32; then printf '%d\n' "$((10#$1))"; return; fi
    local mask length
    mask=$(ipv4_to_int "$1") || return 1
    for ((length=1; length<=32; length++)); do
        if (( mask == ((0xffffffff << (32 - length)) & 0xffffffff) )); then printf '%d\n' "$length"; return; fi
    done
    return 1
}

ipv4_in_subnet() {
    local address network
    address=$(ipv4_to_int "$1") && network=$(ipv4_to_int "$2") && integer_in_range "$3" 1 32 || return 1
    (( (address >> (32 - 10#$3)) == (network >> (32 - 10#$3)) ))
}

ipv4_is_private() {
    local address range network width
    address=$(ipv4_to_int "$1") || return 1
    for range in 10.0.0.0/8 127.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 169.254.0.0/16 \
        198.18.0.0/15 192.0.0.0/24 192.0.2.0/24 198.51.100.0/24 203.0.113.0/24; do
        network=$(ipv4_to_int "${range%/*}")
        width=$((32 - ${range#*/}))
        if (( (address >> width) == (network >> width) )); then return 0; fi
    done
    return 1
}

ipv4_valid() {
    ADDR=$1 awk 'BEGIN {
        s = ENVIRON["ADDR"]
        if (s !~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) exit 1
        if (split(s, p, ".") != 4) exit 1
        for (i = 1; i <= 4; i++) {
            if ((length(p[i]) > 1 && substr(p[i], 1, 1) == "0") || p[i] + 0 > 255) exit 1
        }
    }'
}

expand_ipv6() {
    _v6_addr=$1
    case $_v6_addr in
        *.*:*) return 1 ;;
        *:*.*)
            _v6_tail=${_v6_addr##*:}
            ipv4_valid "$_v6_tail" || return 1 ;;
    esac
    ADDR=$_v6_addr awk '
        function valid_hextet(part) {
            return (length(part) >= 1 && length(part) <= 4 && part ~ /^[0-9a-f]+$/)
        }
        function pad4(part) {
            return substr("0000" part, length(part) + 1)
        }
        BEGIN {
            a = tolower(ENVIRON["ADDR"])
            if (index(a, ":") == 0 || index(a, ":::") > 0) exit 1
            if (index(a, ".") > 0) {
                pos = 0
                for (i = length(a); i >= 1; i--) if (substr(a, i, 1) == ":") { pos = i; break }
                if (pos == 0) exit 1
                split(substr(a, pos + 1), q, ".")
                a = substr(a, 1, pos) sprintf("%x:%x", q[1] * 256 + q[2], q[3] * 256 + q[4])
            }
            if (a !~ /^[0-9a-f:]+$/) exit 1
            if (a ~ /^:[^:]/ || a ~ /[^:]:$/) exit 1
            if (index(a, "::") > 0) {
                if (split(a, halves, "::") != 2) exit 1
                ln = (halves[1] == "") ? 0 : split(halves[1], left, ":")
                rn = (halves[2] == "") ? 0 : split(halves[2], right, ":")
                missing = 8 - ln - rn
                if (missing <= 0) exit 1
                out = ""
                for (i = 1; i <= ln; i++) { if (!valid_hextet(left[i])) exit 1; out = out (out ? ":" : "") pad4(left[i]) }
                for (i = 1; i <= missing; i++) out = out (out ? ":" : "") "0000"
                for (i = 1; i <= rn; i++) { if (!valid_hextet(right[i])) exit 1; out = out (out ? ":" : "") pad4(right[i]) }
            } else {
                if (split(a, parts, ":") != 8) exit 1
                out = ""
                for (i = 1; i <= 8; i++) { if (!valid_hextet(parts[i])) exit 1; out = out (out ? ":" : "") pad4(parts[i]) }
            }
            print out
        }
    '
}

ipv6_in_subnet() {
    local address network length digits bits
    address=$(expand_ipv6 "$1") && network=$(expand_ipv6 "$2") && integer_in_range "$3" 1 128 || return 1
    length=$((10#$3))
    digits=$((length / 4)) bits=$((length % 4))
    address=${address//:/} network=${network//:/}
    [[ ${address:0:digits} == "${network:0:digits}" ]] || return 1
    (( bits == 0 )) || (( (16#${address:digits:1} >> (4 - bits)) == (16#${network:digits:1} >> (4 - bits)) ))
}

validate_network_options() {
    local address
    local -a nameservers
    if [[ -n $IP4_ADDRESS ]]; then ipv4_to_int "$IP4_ADDRESS" >/dev/null || { fail 'Invalid IPv4 address.'; return 1; }; fi
    if [[ -n $IP4_GATEWAY ]]; then ipv4_to_int "$IP4_GATEWAY" >/dev/null || { fail 'Invalid IPv4 gateway.'; return 1; }; fi
    if [[ -n $IP4_MASK ]]; then IP4_MASK=$(ipv4_prefix "$IP4_MASK") || { fail 'Invalid IPv4 prefix or non-contiguous netmask.'; return 1; }; fi
    if [[ -n $IP6_ADDRESS ]]; then expand_ipv6 "$IP6_ADDRESS" >/dev/null || { fail 'Invalid IPv6 address.'; return 1; }; fi
    if [[ -n $IP6_GATEWAY ]]; then expand_ipv6 "$IP6_GATEWAY" >/dev/null || { fail 'Invalid IPv6 gateway.'; return 1; }; fi
    if [[ -n $IP6_MASK ]]; then
        integer_in_range "$IP6_MASK" 1 128 || { fail 'Invalid IPv6 prefix (expected 1–128).'; return 1; }
        IP6_MASK=$((10#$IP6_MASK))
    fi
    [[ "$IP4_DNS$IP6_DNS" != *[$'\r\n']* ]] || { fail 'Provide DNS addresses on one line.'; return 1; }
    read -r -a nameservers <<< "$IP4_DNS"
    for address in "${nameservers[@]}"; do ipv4_to_int "$address" >/dev/null || { fail 'Invalid IPv4 DNS address.'; return 1; }; done
    IP4_DNS=${nameservers[*]}
    read -r -a nameservers <<< "$IP6_DNS"
    for address in "${nameservers[@]}"; do expand_ipv6 "$address" >/dev/null || { fail 'Invalid IPv6 DNS address.'; return 1; }; done
    IP6_DNS=${nameservers[*]}
    if [[ $NETWORK_MODE == dhcp && -n $IP4_ADDRESS$IP4_MASK$IP4_GATEWAY$IP6_ADDRESS$IP6_MASK$IP6_GATEWAY ]]; then
        fail 'Static addresses, prefixes and gateways conflict with --network dhcp.'; return 1
    fi
    if [[ $NETWORK_STACK == ipv6 && -n $IP4_ADDRESS$IP4_MASK$IP4_GATEWAY$IP4_DNS ]]; then fail 'IPv4 options conflict with --networkstack ipv6.'; return 1; fi
    if [[ $NETWORK_STACK == ipv4 || $ENABLE_IPV6 == 0 ]]; then
        [[ $NETWORK_STACK != ipv6 && $NETWORK_STACK != dual && -z $IP6_ADDRESS$IP6_MASK$IP6_GATEWAY$IP6_DNS ]] || {
            fail 'IPv6 options require an enabled IPv6 stack.'; return 1;
        }
    fi
}

default_route() {
    local family=$1 interface=${2:-} routes
    routes=$(ip -"$family" -o route show default 2>/dev/null) || return 0
    awk -v wanted="$interface" '
        $1 == "default" && $0 !~ /(^| )linkdown( |$)/ {
            for (i=2; i<NF; i++) if ($i == "dev") {
                nic=$(i+1)
                if (wanted != "" ? nic == wanted : nic !~ /^(lo$|wg|warp|tailscale|docker|veth|tun|tap|virbr|cni|zt)/) {
                    print; exit
                }
            }
        }' <<< "$routes"
}

route_value() {
    awk -v key="$2" '{ for (i=1; i<NF; i++) if ($i == key) { print $(i+1); exit } }' <<< "$1"
}

network_family_enabled() {
    case $1 in
        4) [[ $NETWORK_STACK != ipv6 ]] ;;
        6) [[ $NETWORK_STACK != ipv4 && $ENABLE_IPV6 == 1 ]] ;;
    esac
}

collect_family() {
    local family=$1 route=$2 line cidr original prefix enabled=0 in_subnet=0 addr_dump stack=ipv$1
    local -n mode=MODE$family addresses=ADDRESSES$family extras=EXTRA$family gate=GATEWAY$family onlink=ONLINK$family direct_route=DIRECT_ROUTE$family
    local -n input_address=IP${family}_ADDRESS input_mask=IP${family}_MASK input_gate=IP${family}_GATEWAY
    mode=off; addresses=(); extras=(); gate=; onlink=0; direct_route=0
    if [[ $family == 6 ]]; then RA6=0; fi
    network_family_enabled "$family" || return 0
    addr_dump=$(ip -"$family" -o addr show dev "$BOOT_IFACE" scope global)
    while IFS= read -r line; do
        [[ -n $line && " $line " != *' tentative '* && " $line " != *' dadfailed '* && " $line " != *' deprecated '* && " $line " != *' temporary '* ]] || continue
        read -r _ _ _ cidr _ <<< "$line"
        addresses+=("$cidr")
        if [[ $family == 6 && " $line " == *' mngtmpaddr '* ]]; then
            RA6=1
            if [[ $mode != dhcp ]]; then mode=slaac; fi
        elif [[ " $line " == *' dynamic '* ]]; then
            if [[ $family == 6 && $cidr == */64 && " $route " == *' proto ra '* ]]; then
                if [[ $mode != dhcp ]]; then mode=slaac; fi
            else
                mode=dhcp
            fi
        else
            extras+=("$cidr")
        fi
    done <<< "$addr_dump"
    if [[ $family == 4 && " $route " == *' proto dhcp '* ]]; then mode=dhcp; fi
    if [[ $family == 6 && " $route " == *' proto ra '* ]]; then
        RA6=1
        if [[ $mode == off ]]; then mode=slaac; fi
    fi
    gate=${input_gate:-$(route_value "$route" via)}
    if [[ $NETWORK_STACK == "$stack" || $NETWORK_STACK == dual ]]; then
        enabled=1
    elif [[ $NETWORK_STACK == auto && ( -n $route || -n $input_address || -n $input_gate || ${#addresses[@]} -gt 0 ) ]]; then
        enabled=1
    fi
    [[ $enabled == 1 ]] || return 0
    if [[ -n $route && -z $gate ]]; then direct_route=1; fi
    if [[ $NETWORK_MODE == dhcp ]]; then mode=dhcp; extras=(); fi
    if [[ $NETWORK_MODE == static || -n $input_address$input_mask$input_gate || $mode == off ]]; then
        mode=static
        extras=()
        original=${addresses[0]:-}
        prefix=${input_mask:-${original#*/}}
        if [[ -n $input_address || -n $input_mask ]]; then
            [[ -n ${input_address:-${original%/*}} && -n $prefix ]] || die "IPv$family requires an address and a prefix."
            addresses=("${input_address:-${original%/*}}/$prefix" "${addresses[@]:1}")
        fi
        (( ${#addresses[@]} )) || die "IPv$family has no static address. Supply an address and prefix or change the stack."
        if [[ $family == 6 ]]; then RA6=0; fi
    fi
    if [[ $family == 6 && $mode == dhcp && $RA6 == 0 && -n $gate ]]; then onlink=1; fi
    if [[ $mode == static && -n $gate ]]; then
        for cidr in "${addresses[@]}"; do
            if "ipv${family}_in_subnet" "$gate" "${cidr%/*}" "${cidr#*/}"; then in_subnet=1; break; fi
        done
        if [[ $in_subnet == 0 || " $route " == *' onlink '* ]]; then onlink=1; fi
    fi
}

query_ipv4_timezone_source() {
    local source=$1 url body
    local -a probe_flags=(-4 --globoff --fail --silent --location --proto '=https' --proto-redir '=https'
        --connect-timeout 8 --max-time 10 --max-filesize 65536)
    case $source in
        ipinfo) url=https://ipinfo.io/timezone ;;
        ipsb) url=https://api.ip.sb/geoip ;;
        ipwhois) url=https://ipwho.is/ ;;
        ifconfig) url=https://ifconfig.co/json ;;
        *) return 1 ;;
    esac
    body=$(curl "${probe_flags[@]}" -- "$url") || return 1
    case $source in
        ipinfo)
            printf '%s\n' "$body" ;;
        ipsb)
            { printf '%s' "$body" | tr '\r\n' '  '; printf '\n'; } | awk '{
                gsub(/\\\//, "/")
                if (match($0, /"timezone"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
                    s = substr($0, RSTART, RLENGTH)
                    sub(/^"timezone"[[:space:]]*:[[:space:]]*"/, "", s)
                    sub(/"$/, "", s)
                    print s
                }
            }' ;;
        ipwhois)
            { printf '%s' "$body" | tr '\r\n' '  '; printf '\n'; } | awk '{
                gsub(/\\\//, "/")
                if ($0 ~ /"success"[[:space:]]*:[[:space:]]*true/ && match($0, /"timezone"[[:space:]]*:[[:space:]]*\{[^}]*"id"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
                    s = substr($0, RSTART, RLENGTH)
                    sub(/.*"id"[[:space:]]*:[[:space:]]*"/, "", s)
                    sub(/"$/, "", s)
                    print s
                }
            }' ;;
        ifconfig)
            { printf '%s' "$body" | tr '\r\n' '  '; printf '\n'; } | awk '{
                gsub(/\\\//, "/")
                if (match($0, /"time_zone"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
                    s = substr($0, RSTART, RLENGTH)
                    sub(/^"time_zone"[[:space:]]*:[[:space:]]*"/, "", s)
                    sub(/"$/, "", s)
                    print s
                }
            }' ;;
    esac
}

detect_timezone() {
    [[ $TARGET_OS != dd && $AUTO_CONFIG == 1 ]] || return 0
    if [[ -n $TIME_ZONE ]]; then return 0; fi
    local -A votes=()
    local -a results=()
    local source candidate count
    for source in ipinfo ipsb ipwhois ifconfig; do
        candidate=$(query_ipv4_timezone_source "$source" 2>/dev/null || true)
        candidate=${candidate//$'\r'/}
        candidate=${candidate//$'\n'/}
        candidate=${candidate#"${candidate%%[![:space:]]*}"}
        candidate=${candidate%"${candidate##*[![:space:]]}"}
        if [[ -n $candidate && ${#candidate} -le 64 ]] && valid_timezone "$candidate"; then
            results+=("$source=$candidate")
            count=$(( ${votes[$candidate]:-0} + 1 ))
            votes[$candidate]=$count
            if (( count >= 2 )); then
                TIME_ZONE=$candidate
                log ' OK ' "Detected public IPv4 timezone: $TIME_ZONE (confirmed by 2 sources: ${results[*]})."
                return 0
            fi
        elif [[ -n $candidate ]]; then
            results+=("$source=invalid")
        else
            results+=("$source=failed")
        fi
    done
    TIME_ZONE=Asia/Singapore
    log WARN "Could not confirm public IPv4 timezone across 2 sources (${results[*]}). Falling back to $TIME_ZONE."
}

detect_region() {
    if [[ -z $REGION ]]; then
        if curl --globoff --fail --silent --location --proto '=https' --proto-redir '=https' --head --connect-timeout 6 --max-time 8 --output /dev/null https://www.wikipedia.org/; then
            REGION=global
        elif curl --globoff --fail --silent --location --proto '=https' --proto-redir '=https' --head --connect-timeout 6 --max-time 8 --output /dev/null https://mirrors.tuna.tsinghua.edu.cn/; then
            REGION=cn
        else
            REGION=global
            log WARN 'Region probes timed out. Using the global mirror list.'
        fi
    fi
}

detect_network() {
    local route4= route6= iface4 iface6
    if network_family_enabled 4; then route4=$(default_route 4 "$ADAPTER"); fi
    if network_family_enabled 6; then route6=$(default_route 6 "$ADAPTER"); fi
    iface4=$(route_value "$route4" dev)
    iface6=$(route_value "$route6" dev)
    case $NETWORK_STACK in
        ipv4) BOOT_IFACE=${ADAPTER:-$iface4} ;;
        ipv6) BOOT_IFACE=${ADAPTER:-$iface6} ;;
        *) BOOT_IFACE=${ADAPTER:-${iface4:-$iface6}} ;;
    esac
    [[ -n $BOOT_IFACE && -r /sys/class/net/$BOOT_IFACE/address ]] || die 'No usable uplink. Select one with --adapter.'
    if [[ $ENABLE_IPV6 == 1 && $NETWORK_STACK =~ ^(auto|dual)$ && -n $iface4 && -n $iface6 && $iface4 != "$iface6" ]]; then
        die 'The IPv4 and IPv6 default routes use different interfaces. Select --adapter or one address family.'
    fi
    MAC_ADDRESS=$(<"/sys/class/net/$BOOT_IFACE/address")
    [[ $MAC_ADDRESS =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ && $MAC_ADDRESS != 00:00:00:00:00:00 ]] || die 'The uplink has no usable Ethernet MAC address.'
    TARGET_IFACE=$BOOT_IFACE
    if [[ $UNITE == 1 ]]; then
        local nic_count=0 nic_dir
        for nic_dir in /sys/class/net/*/device; do
            [[ -e $nic_dir ]] && nic_count=$((nic_count + 1))
        done
        if (( nic_count > 1 )); then
            die '--netdevice-unite cannot safely guarantee eth0 on a multi-NIC host. Omit --netdevice-unite to bind the chosen MAC cleanly.'
        fi
        TARGET_IFACE=eth0
    fi
    collect_family 4 "$route4"
    collect_family 6 "$route6"
    [[ $MODE4 != off || $MODE6 != off ]] || die 'No routable address family was detected.'
    detect_region
    if [[ $REGION == cn ]]; then
        DNS4=${IP4_DNS:-'223.5.5.5 119.29.29.29'} DNS6=${IP6_DNS:-'2400:3200::1 2402:4e00::'}
    else
        DNS4=${IP4_DNS:-'1.1.1.1 8.8.8.8'} DNS6=${IP6_DNS:-'2606:4700:4700::1111 2001:4860:4860::8888'}
    fi
    if [[ $MODE4 == off ]]; then DNS4=; fi
    if [[ $MODE6 == off ]]; then DNS6=; fi
    log ' OK ' "$BOOT_IFACE ($MAC_ADDRESS): IPv4 $MODE4, IPv6 $MODE6. Mirror region: $REGION."
}

# Disk and RAID selection
disk_wwid() {
    local node=/sys/class/block/${1##*/} attribute identifier
    for attribute in wwid device/wwid device/serial; do
        if [ -r "$node/$attribute" ]; then
            identifier=$(tr -d '\r\n' < "$node/$attribute")
            if [ -n "$identifier" ]; then printf '%s\n' "$identifier"; return; fi
        fi
    done
    readlink -f "$node"
}

debian_boot_meta_mb() {
    if [[ $EFI == 1 ]]; then
        printf '%d\n' "$DEBIAN_EFI_MB"
    elif [[ $PARTITION == gpt ]]; then
        printf '%d\n' "$DEBIAN_BIOSGRUB_MB"
    else
        printf '0\n'
    fi
}

debian_disk_min_mb() {
    local index=$1 boot_meta
    boot_meta=$(debian_boot_meta_mb)
    if [[ -n $RAID ]]; then
        printf '%d\n' "$((boot_meta + DEBIAN_BOOT_MB + SWAP_MB + DEBIAN_ROOT_MIN_MB + DEBIAN_ALIGN_MB))"
    elif (( ${#TARGET_DISKS[@]} > 1 )); then
        if (( index == 0 )); then
            printf '%d\n' "$((boot_meta + DEBIAN_BOOT_MB + DEBIAN_PV_MIN_MB + DEBIAN_ALIGN_MB))"
        else
            printf '%d\n' "$((DEBIAN_PV_MIN_MB + DEBIAN_ALIGN_MB))"
        fi
    else
        printf '%d\n' "$((boot_meta + SWAP_MB + DEBIAN_ROOT_MIN_MB + DEBIAN_ALIGN_MB))"
    fi
}

detect_disks() {
    local disk type size read_only transport fs root_source inventory dependencies parent root_disks= minimum=0 min_mb=0 index total_mb=0 total_required_mb=0 boot_meta=0
    local -a writable=() root_candidates=()
    inventory=$(lsblk -bdnpo NAME,TYPE,SIZE,RO,TRAN,FSTYPE)
    while read -r disk type size read_only transport fs; do
        [[ $disk =~ ^/dev/[A-Za-z][A-Za-z0-9_-]*$ && $type == disk && $read_only == 0 && $size != 0 && -b $disk ]] || continue
        [[ $transport != iso9660 && $fs != iso9660 ]] || continue
        writable+=("$disk")
    done <<< "$inventory"
    (( ${#writable[@]} )) || die 'No writable whole disks were found.'
    if [[ $DISK_REQUEST == all ]]; then
        TARGET_DISKS=("${writable[@]}")
    elif [[ -n $DISK_REQUEST ]]; then
        disk=/dev/${DISK_REQUEST#/dev/}
        [[ " ${writable[*]} " == *" $disk "* ]] || die "Not a writable whole disk: $disk."
        TARGET_DISKS=("$disk")
    else
        root_source=$(findmnt -nro SOURCE /)
        root_source=${root_source%%\[*}
        [[ -b $root_source ]] || die 'Cannot identify the root disk. Supply --disk explicitly.'
        root_disks=$(lsblk -snrpo NAME,TYPE "$root_source" | awk '$2=="disk" && !seen[$1]++ {print $1}')
        while IFS= read -r disk; do
            if [[ -n $disk && " ${writable[*]} " == *" $disk "* ]]; then root_candidates+=("$disk"); fi
        done <<< "$root_disks"
        (( ${#root_candidates[@]} == 1 )) || die 'The host root does not identify one writable disk. Supply --disk explicitly.'
        TARGET_DISKS=("${root_candidates[0]}")
    fi
    case $RAID in 0|1) minimum=2 ;; 5) minimum=3 ;; 6|10) minimum=4 ;; esac
    (( ${#TARGET_DISKS[@]} >= minimum )) || die "RAID $RAID requires at least $minimum writable disks."
    if [[ $TARGET_ARCH == arm64 && $LOADER == 1 ]]; then EFI=1; fi
    if [[ $TARGET_OS == debian ]]; then
        if [[ $EFI == 1 ]]; then
            [[ $PARTITION != mbr ]] || die 'UEFI installation requires GPT.'
            PARTITION=gpt
        fi
        PARTITION=${PARTITION:-mbr}
    fi
    for disk in "${TARGET_DISKS[@]}"; do
        read -r size < "/sys/class/block/${disk##*/}/size"
        DISK_SECTORS+=("$size")
        if [[ $TARGET_OS == debian && $PARTITION == mbr ]] && (( size >= 4294967296 )); then PARTITION=gpt; fi
    done
    for index in "${!TARGET_DISKS[@]}"; do
        disk=${TARGET_DISKS[index]} size=${DISK_SECTORS[index]}
        if [[ $TARGET_OS == debian && $AUTO_CONFIG == 1 ]]; then
            min_mb=$(debian_disk_min_mb "$index")
            if (( size < min_mb * 2048 )); then
                die "$disk is too small: $size sectors of 512 bytes ($((size / 2048)) whole MiB); the Debian partition recipe requires at least $min_mb MiB."
            fi
            total_mb=$((total_mb + size / 2048))
        fi
        DISK_WWIDS+=("$(disk_wwid "$disk")")
        if [[ $TARGET_OS != debian ]]; then
            read -r size < "/sys/class/block/${disk##*/}/queue/logical_block_size"
            [[ $size == 512 || $TARGET_OS == dd ]] || die 'The Ubuntu cloud image requires a disk with 512-byte logical sectors.'
        fi
        dependencies=$(lsblk -nrpo NAME,TYPE "$disk")
        while read -r parent type; do
            case $type in
                lvm|raid*|mpath)
                    root_disks=$(lsblk -snrpo NAME,TYPE "$parent" | awk '$2=="disk" {print $1}')
                    while IFS= read -r parent; do
                        [[ " ${TARGET_DISKS[*]} " == *" $parent "* ]] || die "Storage on $disk also uses unselected disk $parent."
                    done <<< "$root_disks" ;;
            esac
        done <<< "$dependencies"
    done
    if [[ $TARGET_OS == debian && $AUTO_CONFIG == 1 && -z $RAID ]] && (( ${#TARGET_DISKS[@]} > 1 )); then
        boot_meta=$(debian_boot_meta_mb)
        total_required_mb=$((boot_meta + DEBIAN_BOOT_MB + ${#TARGET_DISKS[@]} * DEBIAN_ALIGN_MB + SWAP_MB + DEBIAN_ROOT_MIN_MB))
        if (( total_mb < total_required_mb )); then
            die "Combined disk capacity (${total_mb} MiB) is too small for the Debian LVM recipe (requires at least ${total_required_mb} MiB)."
        fi
    fi
    log ' OK ' "Selected target: ${TARGET_DISKS[*]}${RAID:+ (RAID $RAID)}."
}

sh_quote() {
    # POSIX single quotes: BusyBox ash does not accept all Bash printf %q output.
    local value=${1//\'/\'\\\'\'}
    printf "'%s'" "$value"
}

shell_assignments() {
    local key
    for key; do printf '%s=%s\n' "$key" "$(sh_quote "${!key}")"; done
}

generate_disk_guard() {
    local index
    declare -f disk_wwid
    cat <<'GUARD'
verify_disk() {
    disk=$1
    node=/sys/class/block/${disk##*/}
    [ -b "$disk" ] && [ ! -e "$node/partition" ] && [ -r "$node/ro" ] &&
        [ "$(cat "$node/ro")" = 0 ] && [ "$(cat "$node/size")" = "$2" ] &&
        [ -n "$3" ] && [ "$(disk_wwid "$disk")" = "$3" ] || {
        printf '[FAIL] Target disk identity changed: %s\n' "$disk" >&2
        return 1
    }
}
verify_target_disks() {
GUARD
    for index in "${!TARGET_DISKS[@]}"; do
        printf '    verify_disk %s %s %s || return 1\n' "$(sh_quote "${TARGET_DISKS[index]}")" \
            "$(sh_quote "${DISK_SECTORS[index]}")" "$(sh_quote "${DISK_WWIDS[index]}")"
    done
    printf '    return 0\n}\n'
}

# Mirror selection, downloads and checksums
curl_mirror() {
    local url=$1 mirror=${MIRROR:-}
    shift
    local -a flags=("${HTTPS_FLAGS[@]}")
    if [[ $url == http://* && ( $url == "${IMAGE_URL:-}" || ( $mirror == http://* && $url == "${mirror%/}/"* ) ) ]]; then
        flags=("${HTTP_FLAGS[@]}")
    fi
    curl "${flags[@]}" "$@" -- "$url"
}

http_status() {
    curl_mirror "$1" --silent --show-error --head --connect-timeout 12 --max-time 25 --retry 1 --retry-delay 1 --output /dev/null --write-out '%{http_code}'
}

http_ok() {
    local status
    status=$(http_status "$1") && [[ $status == 200 ]]
}

# Verified HTTPS mirror pools (CN and Global maintained separately)
DEBIAN_MIRRORS_CN=(
    https://mirrors.tuna.tsinghua.edu.cn/debian
    https://mirrors.ustc.edu.cn/debian
    https://mirror.nju.edu.cn/debian
    https://mirrors.zju.edu.cn/debian
    https://mirrors.aliyun.com/debian
    https://mirrors.tencent.com/debian
    https://mirrors.huaweicloud.com/debian
)
DEBIAN_MIRRORS_GLOBAL=(
    https://deb.debian.org/debian
    https://ftp.debian.org/debian
    https://ftp.yz.yamagata-u.ac.jp/pub/linux/debian
    https://ftp.acc.umu.se/debian
    https://archive.debian.org/debian
)
DEBIAN_SECURITY_ARCHIVE_CN=(
    https://mirror.nju.edu.cn/debian-archive/debian-security
    https://mirrors.aliyun.com/debian-archive/debian-security
    https://mirrors.tencent.com/debian-archive/debian-security
    https://mirrors.huaweicloud.com/debian-archive/debian-security
)
DEBIAN_SECURITY_GLOBAL=(
    https://security.debian.org/debian-security
    https://archive.debian.org/debian-security
)
DEBIAN_FIRMWARE_CN=(
    https://mirrors.ustc.edu.cn/debian-cdimage/firmware
    https://mirrors.zju.edu.cn/debian-cdimage/firmware
)
DEBIAN_FIRMWARE_GLOBAL=(
    https://cdimage.debian.org/cdimage/firmware
)
ALPINE_MIRRORS_CN=(
    https://mirrors.tuna.tsinghua.edu.cn/alpine
    https://mirrors.ustc.edu.cn/alpine
    https://mirror.nju.edu.cn/alpine
    https://mirrors.zju.edu.cn/alpine
    https://mirrors.aliyun.com/alpine
    https://mirrors.tencent.com/alpine
)
ALPINE_MIRRORS_GLOBAL=(
    https://dl-cdn.alpinelinux.org/alpine
    https://mirrors.edge.kernel.org/alpine
    https://ftp.acc.umu.se/mirror/alpinelinux.org
)
UBUNTU_CLOUD_CN=(
    https://mirrors.tuna.tsinghua.edu.cn/ubuntu-cloud-images
    https://mirrors.ustc.edu.cn/ubuntu-cloud-images
    https://mirror.nju.edu.cn/ubuntu-cloud-images
    https://mirrors.zju.edu.cn/ubuntu-cloud-images
    https://mirrors.huaweicloud.com/ubuntu-cloud-images
)
UBUNTU_CLOUD_GLOBAL=(
    https://cloud-images.ubuntu.com
)

build_mirror_pool() {
    local -n out_pool=$1 cn_pool=$2 global_pool=$3
    local explicit=${4:-} candidate
    local -A seen=()
    out_pool=()
    if [[ -n $explicit ]]; then
        while [[ $explicit == */ ]]; do explicit=${explicit%/}; done
        if [[ -n $explicit ]]; then
            out_pool+=("$explicit")
            seen[$explicit]=1
        fi
    fi
    if [[ $REGION == cn ]]; then
        for candidate in "${cn_pool[@]}"; do
            if [[ -z ${seen[$candidate]:-} ]]; then out_pool+=("$candidate"); seen[$candidate]=1; fi
        done
    fi
    for candidate in "${global_pool[@]}"; do
        if [[ -z ${seen[$candidate]:-} ]]; then out_pool+=("$candidate"); seen[$candidate]=1; fi
    done
}

filter_curl_progress() {
    local ch= at_start=1 in_bar=0
    while IFS= read -r -d '' -n 1 ch; do
        if [[ $ch == $'\r' || $ch == $'\n' ]]; then
            printf '%s' "$ch" >&2
            at_start=1
            in_bar=0
            continue
        fi
        if (( at_start )); then
            case $ch in
                ' ') printf ' ' >&2; continue ;;
                '#'|'='|'-'|'O') in_bar=1; at_start=0 ;;
                *) at_start=0 ;;
            esac
        fi
        if (( in_bar )); then
            case $ch in
                '#') printf '=' >&2 ;;
                '%') printf '%%' >&2; in_bar=0 ;;
                '='|'-'|'O'|' '|[0-9]|'.') printf '%s' "$ch" >&2 ;;
                *) printf '%s' "$ch" >&2; in_bar=0 ;;
            esac
        else
            printf '%s' "$ch" >&2
        fi
    done
}

download_try() {
    local url=$1 destination=$2 label=${3:-}
    local -a common_flags=(--connect-timeout 15 --retry 2 --retry-delay 1 --speed-limit 1024 --speed-time 30 --output "$destination")
    local rc=0
    if [[ -n $label ]]; then
        log INFO "Downloading $label..."
    fi
    if [[ -n $label && -t 2 ]]; then
        # Replace '#' in progress frames so terminal syntax highlighters do not treat the bar as a comment and bleed color into the next line.
        if curl_mirror "$url" --progress-bar "${common_flags[@]}" 2>&1 >/dev/null | filter_curl_progress; then
            rc=${PIPESTATUS[0]}
        else
            rc=${PIPESTATUS[0]}
        fi
    else
        curl_mirror "$url" --silent --show-error "${common_flags[@]}" || rc=$?
    fi
    if (( rc != 0 )) || [[ ! -s $destination ]]; then
        rm -f "$destination"
        return 1
    fi
}

manifest_hash() {
    awk -v wanted="$2" '
        NF==2 {
            name=$2; sub(/^\*/, "", name); sub(/^\.\//, "", name)
            if (name==wanted && length($1)==64 && $1 !~ /[^[:xdigit:]]/) { digest=tolower($1); count++ }
        }
        END { if (count!=1) exit 1; print digest }' "$1"
}

verify_download_try() {
    local directory=$1 name=$2 hash
    hash=$(manifest_hash "$directory/SHA256SUMS" "$3") || return 1
    (cd "$directory"; printf '%s  %s\n' "$hash" "$name" | sha256sum -c -) || return 1
    log ' OK ' "Verified SHA-256: $name."
}

debian_security_ok() {
    local base=$1 suite=$TARGET_CODENAME-security index_base ext raw_file dec_file sample_path
    local awk_program='
        /^Package:[[:space:]]+/ { pkg=$2; next }
        /^Filename:[[:space:]]+/ {
            if (NF == 2 && $2 ~ /^[^\/?#][^[:space:]?#]*\.deb$/ && $2 !~ /(^|\/)\.\.(\/|$)/) {
                if (!first) first=$2
                if (pkg=="openssh-server" && !ssh) ssh=$2
            }
        }
        END {
            if (ssh) print ssh
            else if (first) print first
        }
    '
    index_base=$base/dists/$suite/main/binary-$TARGET_ARCH
    if ! ( http_ok "$base/dists/$suite/InRelease" 2>/dev/null || http_ok "$base/dists/$suite/Release" 2>/dev/null ); then
        return 1
    fi
    dec_file=$WORK_DIR/security-packages.txt
    for ext in xz gz; do
        raw_file=$WORK_DIR/security-packages.$ext
        rm -f "$raw_file" "$dec_file"
        if ! http_ok "$index_base/Packages.$ext" 2>/dev/null || ! download_try "$index_base/Packages.$ext" "$raw_file" 2>/dev/null; then
            continue
        fi
        if [[ $ext == xz ]]; then
            if ! xz -dc "$raw_file" > "$dec_file" 2>/dev/null; then
                rm -f "$raw_file" "$dec_file"
                continue
            fi
        else
            if ! gzip -dc "$raw_file" > "$dec_file" 2>/dev/null; then
                rm -f "$raw_file" "$dec_file"
                continue
            fi
        fi
        sample_path=$(awk "$awk_program" "$dec_file") || sample_path=
        rm -f "$raw_file" "$dec_file"
        if [[ -n $sample_path && $sample_path == *.deb && $sample_path != /* && $sample_path != *..* ]] && http_ok "$base/$sample_path" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

fetch_debian() {
    local candidate url prefix="netboot/debian-installer/$TARGET_ARCH" firmware_url available
    local -a mirrors=() fw_mirrors=()
    build_mirror_pool mirrors DEBIAN_MIRRORS_CN DEBIAN_MIRRORS_GLOBAL "$MIRROR"
    MIRROR_SELECTED=
    for candidate in "${mirrors[@]}"; do
        url=$candidate/dists/$TARGET_CODENAME/main/installer-$TARGET_ARCH/current/images
        if ! http_ok "$url/SHA256SUMS" ||
           ! ( http_ok "$candidate/dists/$TARGET_CODENAME/InRelease" || http_ok "$candidate/dists/$TARGET_CODENAME/Release" ); then
            log WARN "Debian mirror $candidate is unreachable or incomplete; trying next mirror."
            continue
        fi
        log INFO "Trying Debian installer mirror: $candidate"
        if download_try "$url/SHA256SUMS" "$WORK_DIR/SHA256SUMS" &&
           download_try "$url/$prefix/linux" "$WORK_DIR/vmlinuz" "Debian $TARGET_VER_FULL kernel ($TARGET_ARCH)" &&
           download_try "$url/$prefix/initrd.gz" "$WORK_DIR/upstream.initrd" "Debian $TARGET_VER_FULL initrd ($TARGET_ARCH)" &&
           verify_download_try "$WORK_DIR" vmlinuz "$prefix/linux" &&
           verify_download_try "$WORK_DIR" upstream.initrd "$prefix/initrd.gz"; then
            MIRROR_SELECTED=$candidate
            break
        fi
        rm -f "$WORK_DIR/SHA256SUMS" "$WORK_DIR/vmlinuz" "$WORK_DIR/upstream.initrd"
        log WARN "Debian mirror $candidate failed download or SHA-256 verification; trying next mirror."
    done
    [[ -n $MIRROR_SELECTED ]] || die 'All Debian installer mirrors failed download or verification.'
    log ' OK ' "Debian installer mirror selected: $MIRROR_SELECTED"
    SECURITY_URI=
    if [[ $AUTO_CONFIG == 1 ]]; then
        local -a sec_cn=() sec_candidates=()
        local preferred_sec= sec_uri
        for candidate in "${DEBIAN_MIRRORS_CN[@]}"; do
            sec_uri=${candidate%/debian}/debian-security
            sec_cn+=("$sec_uri")
            if [[ $REGION == cn && $MIRROR_SELECTED == "$candidate" ]]; then
                preferred_sec=$sec_uri
            fi
        done
        sec_cn+=("${DEBIAN_SECURITY_ARCHIVE_CN[@]}")
        build_mirror_pool sec_candidates sec_cn DEBIAN_SECURITY_GLOBAL "$preferred_sec"
        for sec_uri in "${sec_candidates[@]}"; do
            if debian_security_ok "$sec_uri"; then
                SECURITY_URI=$sec_uri
                break
            fi
            log WARN "Debian security repository $sec_uri is unreachable or missing packages; trying next mirror."
        done
        if [[ -n $SECURITY_URI ]]; then
            log ' OK ' "Debian security repository selected: $SECURITY_URI"
        else
            log WARN "No working Debian security repository found for $TARGET_CODENAME; continuing without security updates."
        fi
    fi
    if [[ $FIRMWARE == 1 ]]; then
        available=$(df -Pk "$WORK_DIR" | awk 'NR==2 {print $4}')
        (( available >= 2097152 )) || die 'Firmware packaging requires 2 GiB free in the work directory.'
        mkdir -p "$WORK_DIR/firmware"
        build_mirror_pool fw_mirrors DEBIAN_FIRMWARE_CN DEBIAN_FIRMWARE_GLOBAL
        local fw_ok=0
        for candidate in "${fw_mirrors[@]}"; do
            firmware_url=$candidate/$TARGET_CODENAME/current
            if download_try "$firmware_url/SHA256SUMS" "$WORK_DIR/firmware/SHA256SUMS" &&
               download_try "$firmware_url/firmware.cpio.gz" "$WORK_DIR/firmware/firmware.cpio.gz" "Debian $TARGET_VER_FULL firmware" &&
               verify_download_try "$WORK_DIR/firmware" firmware.cpio.gz firmware.cpio.gz; then
                fw_ok=1
                break
            fi
            rm -f "$WORK_DIR/firmware/SHA256SUMS" "$WORK_DIR/firmware/firmware.cpio.gz"
            log WARN "Debian firmware mirror $candidate failed; trying next mirror."
        done
        (( fw_ok == 1 )) || die 'All Debian firmware mirrors failed download or verification.'
    fi
}

select_ubuntu_image() {
    local candidate name=$TARGET_CODENAME-server-cloudimg-$TARGET_ARCH.img hash canonical_hash=
    local -a mirrors=() ordered=()
    build_mirror_pool mirrors UBUNTU_CLOUD_CN UBUNTU_CLOUD_GLOBAL "$MIRROR"
    if download_try "https://cloud-images.ubuntu.com/$TARGET_CODENAME/current/SHA256SUMS" "$WORK_DIR/SHA256SUMS.official"; then
        canonical_hash=$(manifest_hash "$WORK_DIR/SHA256SUMS.official" "$name" 2>/dev/null || true)
        rm -f "$WORK_DIR/SHA256SUMS.official"
    fi
    MIRROR_SELECTED=
    for candidate in "${mirrors[@]}"; do
        if ! http_ok "$candidate/$TARGET_CODENAME/current/SHA256SUMS" || ! http_ok "$candidate/$TARGET_CODENAME/current/$name"; then
            log WARN "Ubuntu cloud mirror $candidate is unreachable; trying next mirror."
            continue
        fi
        if download_try "$candidate/$TARGET_CODENAME/current/SHA256SUMS" "$WORK_DIR/SHA256SUMS" &&
           hash=$(manifest_hash "$WORK_DIR/SHA256SUMS" "$name"); then
            if [[ -n $canonical_hash && $candidate != "$MIRROR" && $candidate != https://cloud-images.ubuntu.com && $hash != "$canonical_hash" ]]; then
                rm -f "$WORK_DIR/SHA256SUMS"
                log WARN "Ubuntu cloud mirror $candidate is out of sync with official SHA256SUMS; trying next mirror."
                continue
            fi
            MIRROR_SELECTED=$candidate
            IMAGE_URL=$candidate/$TARGET_CODENAME/current/$name
            UBU_IMAGE_HASH=$hash
            break
        fi
        rm -f "$WORK_DIR/SHA256SUMS"
        log WARN "Ubuntu cloud mirror $candidate manifest failed; trying next mirror."
    done
    [[ -n $MIRROR_SELECTED ]] || die 'All Ubuntu cloud mirrors failed manifest or image checks.'
    ordered=("$MIRROR_SELECTED")
    for candidate in "${mirrors[@]}"; do
        if [[ $candidate != "$MIRROR_SELECTED" ]]; then ordered+=("$candidate"); fi
    done
    UBU_MIRRORS="${ordered[*]}"
    log ' OK ' "Ubuntu image and SHA-256 manifest located on $MIRROR_SELECTED: $name."
    local apt_base= apt_dir=ubuntu
    local -a apt_candidates=()
    if [[ $TARGET_ARCH == arm64 ]]; then apt_dir=ubuntu-ports; fi
    if [[ $REGION == cn ]]; then
        for candidate in "${UBUNTU_CLOUD_CN[@]}"; do
            if [[ $MIRROR_SELECTED == "$candidate" ]]; then
                apt_candidates+=("${candidate%/ubuntu-cloud-images}")
                break
            fi
        done
        for candidate in "${UBUNTU_CLOUD_CN[@]}"; do
            local base=${candidate%/ubuntu-cloud-images}
            if (( ${#apt_candidates[@]} == 0 )) || [[ $base != "${apt_candidates[0]}" ]]; then
                apt_candidates+=("$base")
            fi
        done
        for candidate in "${apt_candidates[@]}"; do
            if http_ok "$candidate/$apt_dir/dists/$TARGET_CODENAME/Release" &&
               http_ok "$candidate/$apt_dir/dists/$TARGET_CODENAME-updates/Release" &&
               http_ok "$candidate/$apt_dir/dists/$TARGET_CODENAME-security/Release"; then
                apt_base=$candidate
                break
            fi
        done
    fi
    if [[ $TARGET_ARCH == arm64 ]]; then
        APT_URI=https://ports.ubuntu.com/ubuntu-ports SECURITY_URI=https://ports.ubuntu.com/ubuntu-ports
        if [[ -n $apt_base ]]; then APT_URI=$apt_base/ubuntu-ports; SECURITY_URI=$APT_URI; fi
    else
        APT_URI=https://archive.ubuntu.com/ubuntu SECURITY_URI=https://security.ubuntu.com/ubuntu
        if [[ -n $apt_base ]]; then APT_URI=$apt_base/ubuntu; SECURITY_URI=$APT_URI; fi
    fi
}

fetch_alpine() {
    local candidate base architecture=x86_64
    local -a mirrors=()
    if [[ $TARGET_ARCH == arm64 ]]; then architecture=aarch64; fi
    build_mirror_pool mirrors ALPINE_MIRRORS_CN ALPINE_MIRRORS_GLOBAL
    ALPINE_MAIN=
    for candidate in "${mirrors[@]}"; do
        base=$candidate/latest-stable/releases/$architecture/netboot
        if ! http_ok "$base/vmlinuz-lts" || ! http_ok "$base/initramfs-lts" || ! http_ok "$base/modloop-lts" ||
           ! http_ok "$candidate/latest-stable/main/$architecture/APKINDEX.tar.gz" ||
           ! http_ok "$candidate/latest-stable/community/$architecture/APKINDEX.tar.gz"; then
            log WARN "Alpine mirror $candidate is unreachable or incomplete; trying next mirror."
            continue
        fi
        log INFO "Trying Alpine netboot mirror: $candidate"
        if download_try "$base/vmlinuz-lts" "$WORK_DIR/vmlinuz" "Alpine netboot kernel ($architecture)" &&
           download_try "$base/initramfs-lts" "$WORK_DIR/upstream.initrd" "Alpine netboot initramfs ($architecture)" &&
           gzip -t "$WORK_DIR/upstream.initrd" &&
           gzip -dc "$WORK_DIR/upstream.initrd" | cpio --list --quiet 2>/dev/null | awk '/^(\.\/)?init$/ {found=1} END {exit !found}' &&
           download_try "$base/modloop-lts" "$WORK_DIR/modloop-lts" "Alpine netboot modloop ($architecture)"; then
            ALPINE_MAIN=$candidate/latest-stable/main
            MODLOOP_URL=$base/modloop-lts
            break
        fi
        rm -f "$WORK_DIR/vmlinuz" "$WORK_DIR/upstream.initrd" "$WORK_DIR/modloop-lts"
        log WARN "Alpine mirror $candidate failed download or archive check; trying next mirror."
    done
    [[ -n $ALPINE_MAIN ]] || die 'All Alpine latest-stable mirrors failed download.'
    ALPINE_MODLOOP_SHA256=$(sha256sum "$WORK_DIR/modloop-lts")
    ALPINE_MODLOOP_SHA256=${ALPINE_MODLOOP_SHA256%% *}
    log ' OK ' "Downloaded Alpine netboot kernel, initramfs and modloop ($architecture) from ${ALPINE_MAIN%/latest-stable/main}."
    if [[ $TARGET_OS == ubuntu ]]; then
        select_ubuntu_image
    else
        local status
        status=$(http_status "$IMAGE_URL") || die 'The custom image URL did not respond successfully.'
        [[ $status =~ ^2[0-9]{2}$ ]] || die "Custom image URL returned HTTP $status."
        log ' OK ' "Custom image URL accepted (HTTP $status; $IMAGE_TYPE)."
    fi
}

# Debian preseed and target configuration
debian_static_boot() {
    # Debian netcfg cannot express an off-subnet gateway, a default route without a
    # gateway, or a static IPv6 special route alongside static IPv4. Keep MODE4=dhcp
    # on netcfg because configure_uplink debian does not invoke a DHCP client.
    if [[ $MODE4 == static ]] && [[ $DIRECT_ROUTE4 == 1 || ( -n $GATEWAY4 && $ONLINK4 == 1 ) ]]; then
        return 0
    fi
    if [[ $MODE4 != dhcp && $MODE6 == static ]] && [[ $DIRECT_ROUTE6 == 1 || ( -n $GATEWAY6 && $ONLINK6 == 1 ) ]]; then
        return 0
    fi
    return 1
}

generate_debian_network() {
    local cidr
    printf '# Configured by InstallNET\nauto lo\niface lo inet loopback\n\n'
    if [[ $HOTPLUG == 1 ]]; then printf 'auto %s\n' "$TARGET_IFACE"; else printf 'allow-hotplug %s\n' "$TARGET_IFACE"; fi
    if [[ $MODE4 == dhcp ]]; then
        printf 'iface %s inet dhcp\n' "$TARGET_IFACE"
        for cidr in "${EXTRA4[@]}"; do
            printf '    up ip -4 address replace %s dev "$IFACE"\n' "$cidr"
            printf '    down ip -4 address del %s dev "$IFACE"\n' "$cidr"
        done
    elif [[ $MODE4 == static ]]; then
        printf 'iface %s inet static\n    address %s\n' "$TARGET_IFACE" "${ADDRESSES4[0]}"
        for cidr in "${ADDRESSES4[@]:1}"; do
            printf '    up ip -4 address replace %s dev "$IFACE"\n' "$cidr"
            printf '    down ip -4 address del %s dev "$IFACE"\n' "$cidr"
        done
        if [[ -n $GATEWAY4 ]]; then
            printf '    up ip -4 route replace default via %s dev "$IFACE"%s\n' "$GATEWAY4" "$(if [[ $ONLINK4 == 1 ]]; then printf ' onlink'; fi)"
        elif [[ $DIRECT_ROUTE4 == 1 ]]; then
            printf '    up ip -4 route replace default dev "$IFACE"\n'
        fi
    fi
    case $MODE6 in
        slaac) printf 'iface %s inet6 auto\n' "$TARGET_IFACE" ;;
        dhcp) printf 'iface %s inet6 dhcp\n    accept_ra %s\n' "$TARGET_IFACE" "$RA6" ;;
        static)
            printf 'iface %s inet6 static\n    address %s\n    accept_ra 0\n' "$TARGET_IFACE" "${ADDRESSES6[0]}"
            for cidr in "${ADDRESSES6[@]:1}"; do
                printf '    up ip -6 address replace %s dev "$IFACE"\n' "$cidr"
                printf '    down ip -6 address del %s dev "$IFACE"\n' "$cidr"
            done
            if [[ -n $GATEWAY6 ]]; then
                printf '    up ip -6 route replace default via %s dev "$IFACE"%s\n' "$GATEWAY6" "$(if [[ $ONLINK6 == 1 ]]; then printf ' onlink'; fi)"
            elif [[ $DIRECT_ROUTE6 == 1 ]]; then
                printf '    up ip -6 route replace default dev "$IFACE"\n'
            fi ;;
    esac
    if [[ $MODE6 == dhcp || $MODE6 == slaac ]]; then
        for cidr in "${EXTRA6[@]}"; do
            printf '    up ip -6 address replace %s dev "$IFACE"\n' "$cidr"
            printf '    down ip -6 address del %s dev "$IFACE"\n' "$cidr"
        done
        if [[ $MODE6 == dhcp && $RA6 == 0 && -n $GATEWAY6 ]]; then
            printf '    up ip -6 route replace default via %s dev "$IFACE" onlink\n' "$GATEWAY6"
        fi
    fi
}

generate_netplan() {
    local address dns family destination routes_started=0
    local -a static_addresses=("${EXTRA4[@]}" "${EXTRA6[@]}")
    printf 'network:\n  version: 2\n  renderer: networkd\n  ethernets:\n    reinstall-uplink:\n'
    printf '      match:\n        macaddress: "%s"\n      optional: %s\n' "$MAC_ADDRESS" "$(if [[ $HOTPLUG == 1 ]]; then printf false; else printf true; fi)"
    if [[ $UNITE == 1 ]]; then printf '      set-name: "%s"\n' "$TARGET_IFACE"; fi
    printf '      dhcp4: %s\n      dhcp6: %s\n      accept-ra: %s\n' \
        "$(if [[ $MODE4 == dhcp ]]; then printf true; else printf false; fi)" \
        "$(if [[ $MODE6 == dhcp ]]; then printf true; else printf false; fi)" \
        "$(if [[ $RA6 == 1 || $MODE6 == slaac ]]; then printf true; else printf false; fi)"
    if [[ $MODE4 == static ]]; then static_addresses+=("${ADDRESSES4[@]}"); fi
    if [[ $MODE6 == static ]]; then static_addresses+=("${ADDRESSES6[@]}"); fi
    if (( ${#static_addresses[@]} )); then
        printf '      addresses:\n'
        for address in "${static_addresses[@]}"; do printf '        - "%s"\n' "$address"; done
    fi
    for family in 4 6; do
        local -n mode=MODE$family gate=GATEWAY$family flag=ONLINK$family direct_route=DIRECT_ROUTE$family
        if [[ -n $gate ]]; then
            [[ $mode == static || ( $family == 6 && $mode == dhcp && $RA6 == 0 ) ]] || continue
        else
            [[ $direct_route == 1 ]] || continue
        fi
        if [[ $routes_started == 0 ]]; then
            printf '      routes:\n'
            routes_started=1
        fi
        destination=0.0.0.0/0
        if [[ $family == 6 ]]; then destination=::/0; fi
        printf '        - to: "%s"\n' "$destination"
        if [[ -n $gate ]]; then
            printf '          via: "%s"\n' "$gate"
            if [[ $flag == 1 ]]; then
                printf '          on-link: true\n'
            fi
        else
            printf '          scope: link\n'
        fi
    done
    dns=
    if [[ $SET_DNS == 1 || -n $IP4_DNS || $MODE4 == static ]]; then dns=$DNS4; fi
    if [[ $SET_DNS == 1 || -n $IP6_DNS || $MODE6 == static ]]; then dns="$dns $DNS6"; fi
    if [[ -n ${dns// /} ]]; then
        printf '      nameservers:\n        addresses:\n'
        local -a servers
        read -r -a servers <<< "$dns"
        for address in "${servers[@]}"; do printf '          - "%s"\n' "$address"; done
    fi
    if [[ $SET_DNS == 1 || -n $IP4_DNS$IP6_DNS ]]; then
        if [[ $MODE4 == dhcp ]]; then printf '      dhcp4-overrides:\n        use-dns: false\n'; fi
        if [[ $MODE6 == dhcp ]]; then printf '      dhcp6-overrides:\n        use-dns: false\n'; fi
    fi
    return 0
}

generate_ubuntu_sources() {
    if (( TARGET_VER_MAJOR >= 24 )); then
        cat <<SOURCES
Types: deb
URIs: $APT_URI
Suites: $TARGET_CODENAME $TARGET_CODENAME-updates $TARGET_CODENAME-backports
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg

Types: deb
URIs: $SECURITY_URI
Suites: $TARGET_CODENAME-security
Components: main restricted universe multiverse
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
SOURCES
    else
        local pocket
        for pocket in "$TARGET_CODENAME" "$TARGET_CODENAME-updates" "$TARGET_CODENAME-backports"; do
            printf 'deb %s %s main restricted universe multiverse\n' "$APT_URI" "$pocket"
        done
        printf 'deb %s %s-security main restricted universe multiverse\n' "$SECURITY_URI" "$TARGET_CODENAME"
    fi
}

generate_firstboot() {
    local command_base64=
    if [[ -n $FIRSTBOOT_COMMAND ]]; then command_base64=$(printf '%s' "$FIRSTBOOT_COMMAND" | base64 -w0); fi
    cat <<'FIRSTBOOT'
#!/bin/bash
set -Eeuo pipefail
export DEBIAN_FRONTEND=noninteractive
trap 'printf "[FAIL] InstallNET first boot stopped at line %s\n" "$LINENO" >&2' ERR
printf '[INFO] Applying InstallNET first-boot settings.\n'
FIRSTBOOT
    if [[ $TARGET_OS == ubuntu ]]; then
        cat <<'RESIZE'
if [[ -e /var/lib/reinstall-grow-root ]]; then
    root_partition=$(findmnt -nro SOURCE /)
    disk=$(lsblk -no PKNAME "$root_partition")
    number=$(lsblk -no PARTN "$root_partition")
    if growpart "/dev/$disk" "$number"; then
        printf '[ OK ] Expanded the root partition.\n'
    else
        status=$?
        [[ $status == 1 ]] || exit "$status"
        printf '[INFO] No additional contiguous space for the root partition.\n'
    fi
    resize2fs "$root_partition"
    rm -f /var/lib/reinstall-grow-root
fi
RESIZE
        if (( SWAP_MB > 0 )); then
            printf 'swap_mb=%s\n' "$SWAP_MB"
            cat <<'SWAP'
swap_file=/swapfile.reinstall
swap_ready=0
if grep -qs '^/swapfile\.reinstall ' /etc/fstab; then
    swap_ready=1
else
    umask 077
    if ! available=$(df -Pm / | awk 'NR==2 {print $4}') || [[ ! $available =~ ^[0-9]+$ ]]; then
        printf '[WARN] Could not determine free space on /. Skipping swapfile creation.\n' >&2
    elif (( available < swap_mb + 1024 )); then
        printf '[WARN] Skipping swapfile creation: / has %s MiB free; %s MiB required.\n' "$available" "$((swap_mb + 1024))" >&2
    elif dd if=/dev/zero of="$swap_file.tmp" bs=1M count="$swap_mb" status=none && mkswap "$swap_file.tmp" && mv "$swap_file.tmp" "$swap_file"; then
        printf '%s none swap sw 0 0\n' "$swap_file" >> /etc/fstab
        swap_ready=1
    else
        rm -f "$swap_file.tmp"
        printf '[WARN] Could not create %s. Skipping swap activation.\n' "$swap_file" >&2
    fi
fi
if [[ $swap_ready == 1 ]] && ! awk -v path="$swap_file" '$1==path{found=1} END{exit !found}' /proc/swaps; then swapon "$swap_file"; fi
SWAP
        fi
        if [[ $FAIL2BAN == 1 ]]; then
            cat <<'BAN'
apt-get -o Acquire::Retries=3 update
apt-get -o Acquire::Retries=3 install -y --no-install-recommends fail2ban python3-systemd
systemctl enable --now fail2ban.service
BAN
        fi
    fi
    printf 'command_status=0\n'
    if [[ -n $command_base64 ]]; then
        printf "printf '%%s' %s | base64 -d | /bin/bash || command_status=\$?\n" "$(sh_quote "$command_base64")"
    fi
    cat <<'FINISH'
systemctl disable reinstall-firstboot.service
rm -f /etc/systemd/system/reinstall-firstboot.service /usr/local/sbin/reinstall-firstboot
if (( command_status != 0 )); then exit "$command_status"; fi
printf '[ OK ] InstallNET first-boot settings applied.\n'
FINISH
}

generate_target_config() {
    cat <<'CONFIG'
#!/bin/sh
set -eu
umask 022
export DEBIAN_FRONTEND=noninteractive
root=${1:-}
CONFIG
    local ssh_kbd_opt=KbdInteractiveAuthentication
    if [[ ( $TARGET_OS == debian && $TARGET_VER_MAJOR -le 11 ) || ( $TARGET_OS == ubuntu && $TARGET_VER_MAJOR -le 20 ) ]]; then
        ssh_kbd_opt=ChallengeResponseAuthentication
    fi
    shell_assignments TARGET_OS HOST_NAME TIME_ZONE SSH_PORT SSH_PASSWORD SSH_KEY BBR MOTD FAIL2BAN ssh_kbd_opt
    cat <<'CONFIG'
mkdir -p "$root/etc/ssh/sshd_config.d" "$root/root" "$root/etc/vim"
if [ "$SSH_PASSWORD" = yes ]; then root_login=yes; else root_login=prohibit-password; fi
for file in "$root/etc/ssh/sshd_config" "$root"/etc/ssh/sshd_config.d/*.conf; do
    [ -f "$file" ] || continue
    awk '
        {
            line = tolower($0)
            if (line ~ /^[[:space:]]*(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|challengeresponseauthentication|pubkeyauthentication)[[:space:]]/) {
                print "# InstallNET: " $0
            } else {
                print $0
            }
        }
    ' "$file" > "$file.reinstall"
    mv "$file.reinstall" "$file"
done
if ! grep -qEi '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf([[:space:]]|$)' "$root/etc/ssh/sshd_config"; then
    { printf 'Include /etc/ssh/sshd_config.d/*.conf\n'; cat "$root/etc/ssh/sshd_config"; } > "$root/etc/ssh/sshd_config.reinstall"
    mv "$root/etc/ssh/sshd_config.reinstall" "$root/etc/ssh/sshd_config"
fi
printf 'Port %s\nPermitRootLogin %s\nPasswordAuthentication %s\n%s no\nPubkeyAuthentication yes\n' \
    "$SSH_PORT" "$root_login" "$SSH_PASSWORD" "$ssh_kbd_opt" > "$root/etc/ssh/sshd_config.d/00-reinstall.conf"
CONFIG
    if [[ $TARGET_OS == ubuntu ]]; then
        cat <<'CONFIG'
. /root/reinstall.env
printf 'root:%s\n' "$ROOT_PASS_HASH" | chroot "$root" chpasswd -e
CONFIG
        if [[ $TARGET_VER_MAJOR == 24 ]]; then
            cat <<'CONFIG'
mkdir -p "$root/etc/systemd/system/ssh.socket.d"
printf '[Socket]\nListenStream=\nListenStream=%s\n' "$SSH_PORT" > "$root/etc/systemd/system/ssh.socket.d/override.conf"
CONFIG
        fi
    fi
    cat <<'CONFIG'
if [ -n "$SSH_KEY" ]; then
    mkdir -p "$root/root/.ssh"
    chmod 700 "$root/root/.ssh"
    (umask 077; printf '%s\n' "$SSH_KEY" > "$root/root/.ssh/authorized_keys")
    chmod 600 "$root/root/.ssh/authorized_keys"
fi
printf '%s\n' "$HOST_NAME" > "$root/etc/hostname"
awk -v name="$HOST_NAME" '$1=="127.0.1.1" {next} {print} END {print "127.0.1.1\t" name}' \
    "$root/etc/hosts" > "$root/etc/hosts.reinstall"
mv "$root/etc/hosts.reinstall" "$root/etc/hosts"
test -f "$root/usr/share/zoneinfo/$TIME_ZONE"
ln -sfn "/usr/share/zoneinfo/$TIME_ZONE" "$root/etc/localtime"
printf '%s\n' "$TIME_ZONE" > "$root/etc/timezone"
cat > "$root/etc/vim/vimrc.local" <<'VIMRC'
set nocompatible
set backspace=2
set mouse-=a
VIMRC
cat > "$root/root/.bashrc" <<'BASHRC'
case $- in *i*) ;; *) return ;; esac
HISTCONTROL=ignoreboth
shopt -s histappend
PS1='\u@\h:\w\$ '
alias ll='ls -alF --color=auto'
BASHRC
if [ "$MOTD" = 1 ]; then
    printf '\n  %s — installed with InstallNET\n\n' "$HOST_NAME" > "$root/etc/motd"
fi
if [ "$BBR" = 1 ]; then
    mkdir -p "$root/etc/sysctl.d"
    printf 'net.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr\n' > "$root/etc/sysctl.d/99-bbr.conf"
fi
if [ "$FAIL2BAN" = 1 ]; then
    mkdir -p "$root/etc/fail2ban/jail.d"
    printf '[sshd]\nenabled = true\nbackend = systemd\nport = %s\n' "$SSH_PORT" > "$root/etc/fail2ban/jail.d/local.conf"
    if [ "$TARGET_OS" = debian ]; then systemctl enable fail2ban.service; fi
fi
CONFIG
    if [[ $TARGET_OS == ubuntu ]]; then
        cat <<'NETPLAN'
mkdir -p "$root/etc/cloud/cloud.cfg.d" "$root/etc/netplan" "$root/etc/apt/sources.list.d"
printf 'network: {config: disabled}\n' > "$root/etc/cloud/cloud.cfg.d/99-reinstall-disable-net.cfg"
: > "$root/etc/cloud/cloud-init.disabled"
rm -f "$root"/etc/netplan/*.yaml "$root"/etc/netplan/*.yml
(umask 077; cat > "$root/etc/netplan/01-reinstall.yaml" <<'REINSTALL_NETPLAN'
NETPLAN
        generate_netplan
        printf 'REINSTALL_NETPLAN\n)\n'
        if [[ $RA6 == 1 && ( $SET_DNS == 1 || -n $IP4_DNS$IP6_DNS ) ]]; then
            cat <<'RADNS'
mkdir -p "$root/etc/systemd/network/10-netplan-reinstall-uplink.network.d"
printf '[IPv6AcceptRA]\nUseDNS=no\n' > "$root/etc/systemd/network/10-netplan-reinstall-uplink.network.d/90-reinstall-dns.conf"
RADNS
        fi
        if (( TARGET_VER_MAJOR >= 24 )); then
            printf ': > "$root/etc/apt/sources.list"\ncat > "$root/etc/apt/sources.list.d/ubuntu.sources" <<\x27REINSTALL_APT\x27\n'
        else
            printf 'rm -f "$root/etc/apt/sources.list.d/ubuntu.sources"\ncat > "$root/etc/apt/sources.list" <<\x27REINSTALL_APT\x27\n'
        fi
        generate_ubuntu_sources
        printf 'REINSTALL_APT\n'
    else
        printf 'cat > "$root/etc/network/interfaces" <<\x27REINSTALL_INTERFACES\x27\n'
        generate_debian_network
        printf 'REINSTALL_INTERFACES\n'
        if [[ $SET_DNS == 1 || -n $IP4_DNS$IP6_DNS || ( $MODE4 != dhcp && $MODE6 != dhcp && $MODE6 != slaac ) ]]; then
            printf 'rm -f "$root/etc/resolv.conf"\ncat > "$root/etc/resolv.conf" <<\x27REINSTALL_DNS\x27\n'
            local -a servers
            read -r -a servers <<< "$DNS4 $DNS6"
            if (( ${#servers[@]} )); then printf 'nameserver %s\n' "${servers[@]}"; fi
            printf 'REINSTALL_DNS\n'
            if [[ $MODE4 == dhcp || $MODE6 == dhcp ]]; then
                cat <<'DHCPCONF'
mkdir -p "$root/etc/dhcp/dhclient-enter-hooks.d"
printf 'make_resolv_conf() { :; }\n' > "$root/etc/dhcp/dhclient-enter-hooks.d/reinstall-dns"
DHCPCONF
            fi
        fi
        if [[ $MODE4 != off ]]; then
            printf 'printf "\\nprecedence ::ffff:0:0/96  100\\n" >> "$root/etc/gai.conf"\n'
        fi
        printf 'mkdir -p "$root/etc/systemd/network"\n'
        printf 'printf "[Match]\\nMACAddress=%s\\n[Link]\\nNamePolicy=\\nName=%s\\n" > "$root/etc/systemd/network/10-reinstall.link"\n' "$MAC_ADDRESS" "$TARGET_IFACE"
        printf 'if command -v update-initramfs >/dev/null 2>&1; then update-initramfs -u; fi\n'
    fi
    if [[ $TARGET_OS == ubuntu || -n $FIRSTBOOT_COMMAND ]]; then
        if [[ $TARGET_OS == ubuntu && -z $FIRSTBOOT_COMMAND && $SWAP_MB == 0 && $FAIL2BAN == 0 ]]; then
            printf 'if [ -e "$root/var/lib/reinstall-grow-root" ]; then\n'
        fi
        cat <<'UNIT'
mkdir -p "$root/usr/local/sbin" "$root/etc/systemd/system/multi-user.target.wants"
cat > "$root/usr/local/sbin/reinstall-firstboot" <<'REINSTALL_FIRSTBOOT'
UNIT
        generate_firstboot
        cat <<'UNIT'
REINSTALL_FIRSTBOOT
chmod 700 "$root/usr/local/sbin/reinstall-firstboot"
cat > "$root/etc/systemd/system/reinstall-firstboot.service" <<'REINSTALL_UNIT'
[Unit]
Description=InstallNET first-boot configuration
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/reinstall-firstboot

[Install]
WantedBy=multi-user.target
REINSTALL_UNIT
ln -sfn ../reinstall-firstboot.service "$root/etc/systemd/system/multi-user.target.wants/reinstall-firstboot.service"
UNIT
        if [[ $TARGET_OS == ubuntu && -z $FIRSTBOOT_COMMAND && $SWAP_MB == 0 && $FAIL2BAN == 0 ]]; then printf 'fi\n'; fi
    fi
    local kernel_flags
    kernel_flags=$(target_kernel_flags)
    printf 'kernel_flags=%s\n' "$(sh_quote "$kernel_flags")"
    cat <<'GRUB'
if [ "$TARGET_OS" = debian ] || [ -n "$kernel_flags" ]; then
    mkdir -p "$root/etc/default/grub.d"
    printf '%s\n' 'GRUB_TIMEOUT=3' 'GRUB_TIMEOUT_STYLE=menu' > "$root/etc/default/grub.d/99-reinstall.cfg"
    if [ -n "$kernel_flags" ]; then
        printf 'GRUB_CMDLINE_LINUX="$GRUB_CMDLINE_LINUX %s"\n' "$kernel_flags" >> "$root/etc/default/grub.d/99-reinstall.cfg"
    fi
fi
if [ "$TARGET_OS" = debian ]; then
    if [ -d /boot/grub ] && [ ! -e /boot/grub2 ] && [ ! -L /boot/grub2 ]; then ln -s grub /boot/grub2; fi
    update-grub
fi
GRUB
}

partition_suffix() {
    if [[ $1 == *[0-9] ]]; then printf '%sp%s\n' "$1" "$2"; else printf '%s%s\n' "$1" "$2"; fi
}

generate_debian_storage() {
    local label=$PARTITION offset=0 disk partition boot_members= root_members= swap_members= recipe=
    if [[ $label == mbr ]]; then label=msdos; fi
    if [[ $EFI == 1 ]]; then
        recipe="$DEBIAN_EFI_MB $DEBIAN_EFI_MB $DEBIAN_EFI_MB free \$iflabel{ gpt } \$primary{ } \$reusemethod{ } method{ efi } format{ } ."
        offset=1
        printf 'd-i partman-efi/non_efi_system boolean true\nd-i grub-installer/force-efi-extra-removable boolean true\n'
    elif [[ $PARTITION == gpt ]]; then
        recipe="$DEBIAN_BIOSGRUB_MB $DEBIAN_BIOSGRUB_MB $DEBIAN_BIOSGRUB_MB free \$iflabel{ gpt } \$primary{ } method{ biosgrub } ."
        offset=1
    fi
    printf 'd-i partman-partitioning/choose_label select %s\nd-i partman-partitioning/default_label string %s\n' "$label" "$label"
    printf 'd-i partman-auto/disk string %s\n' "${TARGET_DISKS[*]}"
    printf 'd-i partman/default_filesystem string %s\n' "$FILESYSTEM"
    if [[ $SWAP_MB == 0 ]]; then printf 'd-i partman-basicfilesystems/no_swap boolean false\n'; fi
    if [[ -n $RAID ]]; then
        printf 'd-i partman-auto/method string raid\n'
        recipe+=" $DEBIAN_BOOT_MB $DEBIAN_BOOT_MB $DEBIAN_BOOT_MB raid \$primary{ } method{ raid } ."
        if (( SWAP_MB > 0 )); then recipe+=" $SWAP_MB $SWAP_MB $SWAP_MB raid \$primary{ } method{ raid } ."; fi
        recipe+=" $DEBIAN_ROOT_MIN_MB 10000 -1 raid \$primary{ } method{ raid } ."
        for disk in "${TARGET_DISKS[@]}"; do
            partition=$(partition_suffix "$disk" "$((offset + 1))")
            boot_members+="${boot_members:+#}$partition"
            if (( SWAP_MB > 0 )); then
                partition=$(partition_suffix "$disk" "$((offset + 2))")
                swap_members+="${swap_members:+#}$partition"
            fi
            partition=$(partition_suffix "$disk" "$((offset + 2 + (SWAP_MB > 0)))")
            root_members+="${root_members:+#}$partition"
        done
        printf 'd-i partman-auto-raid/recipe string 1 %s 0 ext4 /boot %s . %s %s 0 %s / %s .' \
            "${#TARGET_DISKS[@]}" "$boot_members" "$RAID" "${#TARGET_DISKS[@]}" "$FILESYSTEM" "$root_members"
        if [[ -n $swap_members ]]; then printf ' 1 %s 0 swap - %s .' "${#TARGET_DISKS[@]}" "$swap_members"; fi
        printf '\n'
    elif (( ${#TARGET_DISKS[@]} > 1 )); then
        printf 'd-i partman-auto/method string lvm\nd-i partman-auto-lvm/guided_size string max\n'
        recipe+=" $DEBIAN_BOOT_MB $DEBIAN_BOOT_MB $DEBIAN_BOOT_MB ext4 \$defaultignore{ } \$primary{ } method{ format } format{ } use_filesystem{ } filesystem{ ext4 } mountpoint{ /boot } ."
        for disk in "${TARGET_DISKS[@]}"; do
            recipe+=" $DEBIAN_PV_MIN_MB 10000 -1 free \$defaultignore{ } method{ lvm } device{ $disk } ."
        done
        if (( SWAP_MB > 0 )); then recipe+=" $SWAP_MB $SWAP_MB $SWAP_MB linux-swap \$lvmok{ } lv_name{ swap } method{ swap } format{ } ."; fi
        recipe+=" $DEBIAN_ROOT_MIN_MB 10000 -1 $FILESYSTEM \$lvmok{ } lv_name{ root } method{ format } format{ } use_filesystem{ } filesystem{ $FILESYSTEM } mountpoint{ / } ."
    else
        printf 'd-i partman-auto/method string regular\n'
        if (( SWAP_MB > 0 )); then recipe+=" $SWAP_MB $SWAP_MB $SWAP_MB linux-swap method{ swap } format{ } ."; fi
        recipe+=" $DEBIAN_ROOT_MIN_MB 10000 -1 $FILESYSTEM method{ format } format{ } use_filesystem{ } filesystem{ $FILESYSTEM } mountpoint{ / } ."
    fi
    printf 'd-i partman-auto/choose_recipe select reinstall\nd-i partman-auto/expert_recipe string reinstall :: %s\n' "${recipe# }"
    if [[ -n $RAID ]]; then
        printf 'd-i grub-installer/bootdev string %s\n' "${TARGET_DISKS[*]}"
    else
        printf 'd-i grub-installer/bootdev string %s\n' "${TARGET_DISKS[0]}"
    fi
}

generate_preseed() {
    local mirror=${MIRROR_SELECTED#*://} packages security_components='main contrib non-free'
    local protocol=${MIRROR_SELECTED%%://*}
    local mirror_path=/${mirror#*/}
    if [[ $mirror != */* ]]; then mirror_path=/; fi
    mirror=${mirror%%/*}
    if (( TARGET_VER_MAJOR >= 12 )); then security_components+=' non-free-firmware'; fi
    cat <<PRESEED
d-i debian-installer/locale string en_US.UTF-8
d-i keyboard-configuration/xkb-keymap select us
d-i netcfg/get_hostname string $HOST_NAME
d-i netcfg/hostname string $HOST_NAME
d-i netcfg/get_domain string local
d-i netcfg/wireless_wep string
d-i netcfg/link_wait_timeout string 10
d-i lowmem/low note
d-i hw-detect/load_firmware boolean true
d-i clock-setup/utc boolean true
d-i time/zone string $TIME_ZONE
d-i clock-setup/ntp boolean true
d-i mirror/country string manual
d-i mirror/protocol string $protocol
d-i mirror/$protocol/hostname string $mirror
d-i mirror/$protocol/directory string $mirror_path
d-i mirror/$protocol/proxy string
d-i mirror/suite string $TARGET_CODENAME
d-i mirror/udeb/suite string $TARGET_CODENAME
d-i apt-setup/contrib boolean true
d-i apt-setup/non-free boolean true
d-i apt-setup/services-select multiselect updates
d-i passwd/root-login boolean true
d-i passwd/make-user boolean false
d-i passwd/root-password-crypted password $ROOT_PASS_HASH
d-i partman/early_command string /bin/sh /reinstall/storage.sh
d-i partman-lvm/device_remove_lvm boolean true
d-i partman-md/device_remove_md boolean true
d-i partman-lvm/confirm boolean true
d-i partman-lvm/confirm_nooverwrite boolean true
d-i partman-md/confirm boolean true
d-i partman-md/confirm_nooverwrite boolean true
d-i partman-partitioning/confirm_write_new_label boolean true
d-i partman/choose_partition select finish
d-i partman/confirm boolean true
d-i partman/confirm_nooverwrite boolean true
d-i grub-installer/only_debian boolean true
d-i grub-installer/with_other_os boolean true
d-i finish-install/reboot_in_progress note
d-i pkgsel/upgrade select none
tasksel tasksel/first multiselect standard, ssh-server
popularity-contest popularity-contest/participate boolean false
d-i preseed/late_command string cp /reinstall/reinstall-post.sh /target/tmp/reinstall-post.sh && in-target /bin/bash -e /tmp/reinstall-post.sh && rm -f /target/tmp/reinstall-post.sh
PRESEED
    if (( TARGET_VER_MAJOR >= 12 )); then printf 'd-i apt-setup/non-free-firmware boolean true\n'; fi
    if [[ -n $SECURITY_URI ]]; then
        if [[ $SECURITY_URI == https://* && $protocol != https ]]; then
            printf 'd-i base-installer/includes string ca-certificates\n'
        fi
        printf 'd-i apt-setup/local0/repository string %s %s-security %s\n' "$SECURITY_URI" "$TARGET_CODENAME" "$security_components"
        printf 'd-i apt-setup/local0/source boolean false\n'
    fi
    if debian_static_boot; then
        printf 'd-i netcfg/enable boolean false\n'
    else
        printf 'd-i preseed/early_command string /bin/sh /reinstall/debian-network.sh\n'
        printf 'd-i netcfg/choose_interface select auto\n'
        if [[ $MODE4 == static ]]; then
            local ip4_addr=${ADDRESSES4[0]%/*} ip4_mask
            ip4_mask=$(prefix_to_ipv4_mask "${ADDRESSES4[0]#*/}")
            cat <<STATIC4
d-i netcfg/disable_autoconfig boolean true
d-i netcfg/get_ipaddress string $ip4_addr
d-i netcfg/get_netmask string $ip4_mask
d-i netcfg/get_gateway string ${GATEWAY4:-none}
d-i netcfg/get_nameservers string $DNS4
d-i netcfg/confirm_static boolean true
STATIC4
        elif [[ $MODE4 == off && $MODE6 == static ]]; then
            local ip6_addr=${ADDRESSES6[0]%/*} ip6_prefix=${ADDRESSES6[0]#*/}
            cat <<STATIC6
d-i netcfg/disable_autoconfig boolean true
d-i netcfg/get_ipaddress string $ip6_addr/$ip6_prefix
d-i netcfg/get_gateway string ${GATEWAY6:-none}
d-i netcfg/get_nameservers string $DNS6
d-i netcfg/confirm_static boolean true
STATIC6
        fi
    fi
    if [[ $CLOUD_KERNEL == 1 ]]; then printf 'd-i base-installer/kernel/image string linux-image-cloud-%s\n' "$TARGET_ARCH"; fi
    packages='openssh-server ca-certificates curl wget vim sudo cron dnsutils file'
    if [[ $FAIL2BAN == 1 ]]; then packages+=' fail2ban python3-systemd'; fi
    printf 'd-i pkgsel/include string %s\n' "$packages"
    generate_debian_storage
}

# Alpine initramfs bootstrap and offline image installation
generate_boot_network() {
    cat <<'NETWORK'
#!/bin/sh
NETWORK
    shell_assignments MAC_ADDRESS TARGET_IFACE UNITE MODE4 MODE6 RA6 GATEWAY4 GATEWAY6 ONLINK4 ONLINK6 DIRECT_ROUTE4 DIRECT_ROUTE6 DNS4 DNS6
    local cidrs4=${ADDRESSES4[*]} cidrs6=${ADDRESSES6[*]} extra4=${EXTRA4[*]} extra6=${EXTRA6[*]} force_dns=0
    if [[ $SET_DNS == 1 || -n $IP4_DNS$IP6_DNS ]]; then force_dns=1; fi
    shell_assignments cidrs4 cidrs6 extra4 extra6 force_dns
    declare -f ipv4_valid expand_ipv6
    cat <<'NETWORK'
find_uplink_once() {
    for address_file in /sys/class/net/*/address; do
        [ -r "$address_file" ] || continue
        if [ "$(cat "$address_file")" = "$MAC_ADDRESS" ]; then
            path=${address_file%/address}
            printf '%s\n' "${path##*/}"
            return 0
        fi
    done
    return 1
}

find_uplink() {
    remaining=15
    while [ "$remaining" -gt 0 ]; do
        if find_uplink_once; then return 0; fi
        remaining=$((remaining - 1))
        sleep 1
    done
    printf '[FAIL] No network interface with MAC %s\n' "$MAC_ADDRESS" >&2
    return 1
}

set_static() {
    family=$1 addresses=$2 gateway=$3 onlink=$4 direct_route=$5
    for cidr in $addresses; do ip -"$family" address replace "$cidr" dev "$uplink" || return 1; done
    if [ -n "$gateway" ]; then
        if [ "$onlink" = 1 ]; then
            ip -"$family" route replace "$gateway" dev "$uplink" || return 1
        fi
        ip -"$family" route replace default via "$gateway" dev "$uplink" || return 1
    elif [ "$direct_route" = 1 ]; then
        ip -"$family" route replace default dev "$uplink" || return 1
    fi
}

has_valid_nameserver() {
    [ -r /etc/resolv.conf ] || return 1
    awk '{sub(/[#;].*/, "")} NF==2 && $1=="nameserver" {print $2}' /etc/resolv.conf | {
        while IFS= read -r ns; do
            case $ns in
                *:*)
                    base=${ns%%%*}
                    zone=${ns#"$base"}
                    if [ -n "$zone" ]; then
                        zone=${zone#%}
                        case $zone in ''|*[!A-Za-z0-9_.-]*) continue ;; esac
                    fi
                    expanded=$(expand_ipv6 "$base") || continue
                    if [ "$expanded" != '0000:0000:0000:0000:0000:0000:0000:0000' ]; then exit 0; fi ;;
                *.*)
                    if [ "$ns" != 0.0.0.0 ] && ipv4_valid "$ns"; then exit 0; fi ;;
            esac
        done
        exit 1
    }
}

configure_uplink() {
    uplink=$(find_uplink) || return 1
    ip link set dev lo up || return 1
    ip link set dev "$uplink" up || return 1
    case $MODE6 in
        slaac|dhcp)
            if [ "$RA6" = 1 ] || [ "$MODE6" = slaac ]; then
                printf '2\n' > "/proc/sys/net/ipv6/conf/$uplink/accept_ra" || return 1
            fi ;;
        static|off)
            if [ -w "/proc/sys/net/ipv6/conf/$uplink/accept_ra" ]; then
                printf '0\n' > "/proc/sys/net/ipv6/conf/$uplink/accept_ra" || return 1
            fi ;;
    esac
    if [ "$MODE4" = static ]; then set_static 4 "$cidrs4" "$GATEWAY4" "$ONLINK4" "$DIRECT_ROUTE4" || return 1; fi
    if [ "$MODE6" = static ]; then set_static 6 "$cidrs6" "$GATEWAY6" "$ONLINK6" "$DIRECT_ROUTE6" || return 1; fi
    if [ "$1" = alpine ]; then
        if [ "$MODE4" = dhcp ]; then
            if ! udhcpc -i "$uplink" -f -q -n -t 8 -T 3; then
                [ "$MODE6" != off ] || return 1
                printf '[WARN] No DHCPv4 lease. Trying IPv6.\n'
            fi
        fi
        if [ "$MODE6" = dhcp ]; then
            if ! /bin/busybox udhcpc6 -i "$uplink" -O dns -s /reinstall/udhcpc6-hook -f -q -n -t 6 -T 3; then
                [ "$MODE4" != off ] || return 1
                printf '[WARN] No DHCPv6 lease. Continuing with the other configured stack.\n'
            fi
            if [ "$RA6" = 0 ]; then set_static 6 "$extra6" "$GATEWAY6" "$ONLINK6" "$DIRECT_ROUTE6" || return 1; fi
        fi
        set_static 4 "$extra4" '' 0 0 || return 1
        if [ "$RA6" = 1 ]; then set_static 6 "$extra6" '' 0 0 || return 1; fi
    fi
    if [ "$MODE6" != off ]; then
        ipv6_ready=0
        ipv6_state=timeout
        remaining=20
        while [ "$remaining" -gt 0 ]; do
            addr6=$(ip -6 address show dev "$uplink" scope global 2>/dev/null || true)
            if printf '%s\n' "$addr6" | grep -E 'inet6 ' | grep -qv -E 'tentative|dadfailed'; then
                ipv6_ready=1
                break
            fi
            if printf '%s\n' "$addr6" | grep -q 'dadfailed'; then
                ipv6_state=dadfailed
                break
            fi
            remaining=$((remaining - 1))
            sleep 1
        done
        if [ "$ipv6_ready" != 1 ]; then
            if [ "$MODE4" = off ]; then
                printf '[FAIL] IPv6 address on %s is not ready (%s).\n' "$uplink" "$ipv6_state" >&2
                return 1
            fi
            printf '[WARN] IPv6 address on %s is not ready (%s). Continuing with IPv4.\n' "$uplink" "$ipv6_state" >&2
        fi
    fi
    if [ "$force_dns" = 1 ] || ! has_valid_nameserver; then
        { for dns in $DNS4 $DNS6; do printf 'nameserver %s\n' "$dns"; done; } > /etc/resolv.conf || return 1
    fi
    printf '[ OK ] Configured install uplink %s (%s).\n' "$uplink" "$MAC_ADDRESS"
}
NETWORK
}

generate_debian_network_hook() {
    generate_boot_network
    printf 'set -eu\n'
    if debian_static_boot; then
        cat <<'HOOK'
if ! find_uplink_once >/dev/null 2>&1; then
    if command -v udevadm >/dev/null 2>&1; then udevadm settle 2>/dev/null || true; fi
    if [ -x /usr/bin/ethdetect ]; then /usr/bin/ethdetect >/dev/null 2>&1 || true; fi
fi
configure_uplink debian
HOOK
    else
        cat <<'HOOK'
if uplink=$(find_uplink_once); then
    debconf-set netcfg/choose_interface "$uplink"
else
    printf '[INFO] No interface with MAC %s yet. Debian installer will select the interface automatically.\n' "$MAC_ADDRESS"
fi
HOOK
    fi
}

generate_debian_disk_hook() {
    printf '#!/bin/sh\nset -eu\n'
    generate_disk_guard
    printf '%s\n' 'if ! verify_target_disks; then' \
        '    printf "[FAIL] Partitioning stopped. Check disk identities in the installer console.\n" > /dev/console' \
        '    while :; do sleep 3600; done' 'fi'
}

generate_alpine_env() {
    local TARGET_DISK=${TARGET_DISKS[0]}
    local UBU_IMAGE_HASH=${UBU_IMAGE_HASH:-} UBU_MIRRORS=${UBU_MIRRORS:-}
    shell_assignments TARGET_OS TARGET_DISK TARGET_CODENAME TARGET_ARCH IMAGE_URL IMAGE_TYPE ALPINE_MAIN ALPINE_MODLOOP_SHA256 \
        CONSOLE EFI UBU_IMAGE_HASH UBU_MIRRORS ROOT_PASS_HASH
}

generate_alpine_runner() {
    cat <<'ALPINE'
#!/bin/ash
set -eu
set -o pipefail
umask 077
. /root/reinstall.env
. /root/reinstall-disk-guard.sh

mkdir -p /var/log
log_file=/var/log/reinstall.log
serial=/dev/${CONSOLE%%,*}
set -- "$log_file"
if [ -c /dev/tty0 ]; then set -- "$@" /dev/tty0; fi
if [ -n "$CONSOLE" ] && [ "$serial" != /dev/tty0 ] && [ -c "$serial" ]; then set -- "$@" "$serial"
elif [ -r /sys/class/tty/console/active ]; then
    for terminal in $(cat /sys/class/tty/console/active); do
        case $terminal in ttyS*|ttyAMA*|hvc*) if [ -c "/dev/$terminal" ]; then set -- "$@" "/dev/$terminal"; fi ;; esac
    done
fi
if [ "$#" = 1 ] && [ -c /dev/console ]; then set -- "$@" /dev/console; fi
log_pipe=/var/log/reinstall.pipe
mkfifo "$log_pipe"
tee -a "$@" < "$log_pipe" >/dev/null &
log_pid=$!
exec 3>&1 4>&2 > "$log_pipe" 2>&1
rm "$log_pipe"

step=starting
finish() {
    status=$?
    trap - EXIT
    if [ "$status" -ne 0 ]; then
        printf '[FAIL] Stopped during %s (exit %s). Automatic reboot cancelled.\n' "$step" "$status"
        cd /
        for target in /mnt/sys /mnt/proc /mnt/dev /mnt/boot/efi /mnt/boot /mnt /tmp/reinstall-probe /tmp/reinstall-images; do
            if mountpoint -q "$target"; then umount "$target" || printf '[WARN] Could not unmount %s\n' "$target"; fi
        done
    fi
    exec 1>&3 2>&4 3>&- 4>&-
    wait "$log_pid" || printf '[WARN] Could not flush all InstallNET logs.\n' >&2
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

stop() { printf '[FAIL] %s\n' "$*"; exit 1; }
notice() { printf '[INFO] %s\n' "$*"; }
complete() { printf '[ OK ] %s\n' "$*"; }
ALPINE
    declare -f manifest_hash
    printf '\nfetch() {\n    progress_flag="--silent --show-error"\n    if [ "$1" = --progress ]; then progress_flag="--progress-bar"; shift; fi\n    url=$1\n    shift\n    case $url in\n'
    printf '        http://*) set -- %s $progress_flag "$@" ;;\n' "${HTTP_FLAGS[*]}"
    printf '        *) set -- %s $progress_flag "$@" ;;\n' "${HTTPS_FLAGS[*]}"
    cat <<'ALPINE'
    esac
    curl --connect-timeout 15 --speed-limit 1024 --speed-time 60 "$@" -- "$url"
}

verify_writable_target() {
    verify_target_disks
    [ "$(lsblk -dnro TYPE "$TARGET_DISK")" = disk ] || stop 'The target is not a whole disk.'
    [ "$(blockdev --getro "$TARGET_DISK")" = 0 ] || stop 'The target disk is read-only.'
    children=$(lsblk -nrpo NAME,MOUNTPOINT "$TARGET_DISK")
    if printf '%s\n' "$children" | awk 'NF>1 {busy=1} END {exit !busy}'; then stop 'A target partition is mounted or in use as swap.'; fi
    devices=$(lsblk -nrpo NAME "$TARGET_DISK")
    for device in $devices; do
        for holder in /sys/class/block/"${device##*/}"/holders/*; do
            [ ! -e "$holder" ] || stop "An active volume still uses $device."
        done
    done
}

refresh_partitions() {
    sync
    if ! partprobe "$TARGET_DISK"; then blockdev --rereadpt "$TARGET_DISK"; fi
    mdev -s
}

find_ubuntu_partitions() {
    root_part= boot_part= efi_part=
    mkdir -p /tmp/reinstall-probe
    partitions=$(lsblk -nrpo NAME,TYPE "$TARGET_DISK" | awk '$2=="part" {print $1}')
    [ -n "$partitions" ] || stop 'The written image has no recognized partitions.'
    for partition in $partitions; do
        filesystem=$(blkid -p -s TYPE -o value "$partition" 2>/dev/null) || continue
        case $filesystem in
            ext4) mount -o ro,noload "$partition" /tmp/reinstall-probe ;;
            vfat) mount -o ro "$partition" /tmp/reinstall-probe ;;
            *) continue ;;
        esac
        if [ "$filesystem" = ext4 ] && [ -f /tmp/reinstall-probe/etc/os-release ] &&
            grep -qxE 'ID="?ubuntu"?' /tmp/reinstall-probe/etc/os-release; then
            [ -z "$root_part" ] || stop 'The image contains multiple Ubuntu root filesystems.'
            root_part=$partition
        elif [ "$filesystem" = ext4 ] && [ -f /tmp/reinstall-probe/grub/grub.cfg ]; then
            [ -z "$boot_part" ] || stop 'The image contains multiple GRUB boot filesystems.'
            boot_part=$partition
        elif [ "$filesystem" = vfat ] && [ -d /tmp/reinstall-probe/EFI ]; then
            [ -z "$efi_part" ] || stop 'The image contains multiple EFI system partitions.'
            efi_part=$partition
        fi
        umount /tmp/reinstall-probe
    done
    [ -n "$root_part" ] || stop 'Cannot identify an Ubuntu root partition.'
    if [ "$EFI" = 1 ]; then [ -n "$efi_part" ] || stop 'The image has no usable EFI system partition.'; fi
    complete "Ubuntu partitions: root=$root_part boot=${boot_part:-on-root} EFI=${efi_part:-none}."
}

write_ubuntu() {
    step='downloading and verifying the Ubuntu image'
    [ -n "${UBU_MIRRORS:-}" ] || stop 'No Ubuntu cloud mirrors were configured.'
    mkdir -p /tmp/reinstall-images
    image=${IMAGE_URL##*/}
    downloaded=0
    for mirror_base in $UBU_MIRRORS; do
        candidate_sums="$mirror_base/$TARGET_CODENAME/current/SHA256SUMS"
        candidate_img="$mirror_base/$TARGET_CODENAME/current/$image"
        cd /
        if mountpoint -q /tmp/reinstall-images; then umount /tmp/reinstall-images || stop 'Could not reset image staging tmpfs.'; fi
        if ! image_size=$(fetch "$candidate_img" --head --output /dev/null --write-out '%header{content-length}'); then
            printf '[WARN] Ubuntu mirror %s failed size probe; trying next mirror.\n' "$mirror_base"
            continue
        fi
        case $image_size in
            ''|0*|*[!0-9]*|????????????*)
                printf '[WARN] Ubuntu mirror %s reported an invalid image size; trying next mirror.\n' "$mirror_base"
                continue ;;
        esac
        memory_available=$(awk '/^MemAvailable:/ {print $2*1024; exit}' /proc/meminfo | awk '{printf "%.0f\n", $1}')
        if [ "$memory_available" -lt "$((image_size + 100 * 1024 * 1024))" ]; then
            printf '[WARN] Ubuntu mirror %s reported image size exceeding available RAM; trying next mirror.\n' "$mirror_base"
            continue
        fi
        mount -t tmpfs -o "size=$((image_size + 16 * 1024 * 1024)),mode=0700" tmpfs /tmp/reinstall-images
        # Reenter the directory after mounting over it.
        cd /tmp/reinstall-images
        if ! fetch "$candidate_sums" --max-filesize 8388608 --output SHA256SUMS; then
            printf '[WARN] Failed to download SHA256SUMS from %s; trying next mirror.\n' "$mirror_base"
            continue
        fi
        if ! digest=$(manifest_hash SHA256SUMS "$image") || [ "$digest" != "$UBU_IMAGE_HASH" ]; then
            printf '[WARN] Ubuntu mirror %s manifest does not match staged checksum; trying next mirror.\n' "$mirror_base"
            continue
        fi
        notice "Downloading $image ($(((image_size + 1048575) / 1048576)) MiB) from $mirror_base..."
        if ! fetch --progress "$candidate_img" --max-filesize "$image_size" --output "$image"; then
            printf '[WARN] Failed to download %s from %s; trying next mirror.\n' "$image" "$mirror_base"
            continue
        fi
        if ! printf '%s  %s\n' "$digest" "$image" | sha256sum -c -; then
            printf '[WARN] Checksum mismatch for %s from %s; trying next mirror.\n' "$image" "$mirror_base"
            continue
        fi
        downloaded=1
        break
    done
    if [ "$downloaded" != 1 ]; then
        cd /
        stop 'All Ubuntu cloud mirrors failed to download and verify the image.'
    fi
    size=$(qemu-img info -f qcow2 --output=json "$image" | awk '/"virtual-size"[[:space:]]*:/ {gsub(/[^0-9]/,"",$0); print; exit}')
    case $size in ''|*[!0-9]*) stop 'Cannot read the expanded QCOW2 size.' ;; esac
    [ "$size" -gt 0 ] && [ "$size" -le "$(blockdev --getsize64 "$TARGET_DISK")" ] || stop 'The expanded image is larger than the target disk.'
    complete 'Ubuntu image checksum and target capacity verified.'
    verify_writable_target
    step='writing and refreshing the Ubuntu disk'
    notice "Converting the verified QCOW2 image to raw on $TARGET_DISK."
    qemu-img convert -f qcow2 -O raw -n -S 0 -p "$image" "$TARGET_DISK"
    cd /
    umount /tmp/reinstall-images
    refresh_partitions
    complete "Ubuntu disk image written to $TARGET_DISK."

    step='identifying and expanding Ubuntu partitions'
    find_ubuntu_partitions
    part_number=$(cat "/sys/class/block/${root_part##*/}/partition")
    grow_root=0
    if growpart "$TARGET_DISK" "$part_number" && refresh_partitions && resize2fs "$root_part"; then
        complete 'Ubuntu root filesystem expanded.'
    else
        grow_root=1
        notice 'Root filesystem expansion will be checked again at first boot.'
    fi
    step='configuring Ubuntu offline'
    notice 'Applying Ubuntu settings to the mounted target system.'
    mkdir -p /mnt
    mount "$root_part" /mnt
    if [ -n "$boot_part" ]; then mount "$boot_part" /mnt/boot; fi
    if [ -n "$efi_part" ]; then mkdir -p /mnt/boot/efi; mount "$efi_part" /mnt/boot/efi; fi
    mount -o bind /dev /mnt/dev
    mount -t proc proc /mnt/proc
    mount -t sysfs sysfs /mnt/sys
    if [ "$grow_root" = 1 ]; then touch /mnt/var/lib/reinstall-grow-root; fi
    /bin/ash /root/reinstall-config.sh /mnt
    chroot /mnt ssh-keygen -A
    mkdir -p /mnt/run/sshd
    chroot /mnt sshd -t
    chroot /mnt netplan generate
    if [ "$EFI" = 1 ]; then
        case $TARGET_ARCH in amd64) fallback=BOOTX64.EFI ;; arm64) fallback=BOOTAA64.EFI ;; esac
        if [ ! -f "/mnt/boot/efi/EFI/BOOT/$fallback" ]; then
            chroot /mnt grub-install --efi-directory=/boot/efi --no-nvram --removable
        fi
    fi
    chroot /mnt update-grub
    umount /mnt/sys /mnt/proc /mnt/dev
    if [ -n "$efi_part" ]; then umount /mnt/boot/efi; fi
    if [ -n "$boot_part" ]; then umount /mnt/boot; fi
    umount /mnt
    complete 'Ubuntu credentials, networking, package sources and bootloader configured.'
}

image_stream() {
    case $IMAGE_TYPE in
        gz) fetch "$IMAGE_URL" | gzip -dc ;;
        xz) fetch "$IMAGE_URL" | xz -dc ;;
        raw) fetch "$IMAGE_URL" ;;
        *) stop 'Unknown custom image format.' ;;
    esac
}

write_custom_image() {
    step='checking the custom image response'
    code=$(fetch "$IMAGE_URL" --head --output /dev/null --write-out '%{http_code}')
    case $code in 2[0-9][0-9]) ;; *) stop "Custom image URL returned HTTP $code." ;; esac
    verify_writable_target
    step='downloading, decompressing and writing the custom image'
    notice "Streaming $IMAGE_TYPE image to $TARGET_DISK."
    # Read one complete logical sector first so an empty/truncated stream cannot
    # pass a successful zero-byte dd. Do not retry a partially written stream.
    sector_size=$(blockdev --getss "$TARGET_DISK")
    image_stream | {
        dd iflag=fullblock bs="$sector_size" count=1 of=/tmp/reinstall-image-header status=none
        [ "$(wc -c < /tmp/reinstall-image-header)" -eq "$sector_size" ] || stop 'The custom image has no complete first sector.'
        { cat /tmp/reinstall-image-header; cat; } | dd of="$TARGET_DISK" bs=4M iflag=fullblock conv=fsync status=progress
    }
    complete "Custom image written to $TARGET_DISK."
}

step='checking the Alpine module image'
mountpoint -q /.modloop && [ -d "/.modloop/modules/$(uname -r)" ] || stop 'The Alpine module image did not mount for this kernel.'
printf '%s  %s\n' "$ALPINE_MODLOOP_SHA256" /lib/modloop-lts | sha256sum -c -
complete 'Alpine kernel module image verified.'
step='installing Alpine runtime packages'
printf '%s\n%s\n' "$ALPINE_MAIN" "${ALPINE_MAIN%/main}/community" > /etc/apk/repositories
notice 'Installing image writer tools in the temporary Alpine system.'
if [ "$TARGET_OS" = ubuntu ]; then
    apk add --no-cache qemu-img curl ca-certificates util-linux lsblk sfdisk e2fsprogs e2fsprogs-extra parted coreutils dosfstools cloud-utils-growpart
    write_ubuntu
else
    apk add --no-cache curl ca-certificates xz gzip util-linux lsblk coreutils
    write_custom_image
fi
step='flushing disks and rebooting'
sync
complete 'Installation finished. Rebooting.'
exec 1>&3 2>&4 3>&- 4>&-
wait "$log_pid" || printf '[WARN] Could not flush all InstallNET logs.\n' >&2
exec reboot
ALPINE
}

# Initramfs extraction, injection and repacking
inject_alpine() {
    local tree=$1
    mkdir -p "$tree/etc/local.d" "$tree/root" "$tree/reinstall"
    generate_boot_network > "$tree/reinstall/network.sh"
    generate_alpine_env > "$tree/root/reinstall.env"
    generate_disk_guard > "$tree/root/reinstall-disk-guard.sh"
    generate_alpine_runner > "$tree/etc/local.d/reinstall.start"
    chmod 700 "$tree/etc/local.d/reinstall.start"
    if [[ $TARGET_OS == ubuntu ]]; then generate_target_config > "$tree/root/reinstall-config.sh"; fi
    cat > "$tree/reinstall/udhcpc6-hook" <<'HOOK'
#!/bin/sh
set -eu
case $1 in
    bound|renew)
        if [ -n "${ipv6:-}" ]; then ip -6 address replace "$ipv6/128" dev "$interface"; fi
        if [ -n "${dns:-}" ]; then
            for server in $dns; do
                if ! SERVER=$server awk '{sub(/[#;].*/, "")} NF==2 && $1=="nameserver" && $2==ENVIRON["SERVER"] {found=1} END{exit !found}' /etc/resolv.conf 2>/dev/null; then
                    printf 'nameserver %s\n' "$server" >> /etc/resolv.conf
                fi
            done
        fi ;;
esac
HOOK
    chmod 700 "$tree/reinstall/udhcpc6-hook"
    awk '
        /^configure_ip\(\)[[:space:]]*\{/ {
            count++
            print
            print "\t[ -n \"$MAC_ADDRESS\" ] && return 0"
            print "\t. /reinstall/network.sh"
            print "\tif configure_uplink alpine; then return 0; fi"
            print "\trecovery_shell \"InstallNET could not configure the uplink.\""
            print "\texit 1"
            next
        }
        { print }
        END { if (count!=1) exit 1 }
    ' "$tree/init" > "$tree/init.network" || die 'Unsupported Alpine initramfs networking layout.'
    # In the diskless branch the last switch_root follows the APK bootstrap and
    # mount relocation. Find it after generating the network changes above.
    local switch_line
    switch_line=$(awk '/^[[:space:]]*exec[[:space:]]+((\/bin\/)?busybox[[:space:]]+)?switch_root[[:space:]]/ {line=NR} END{if(!line) exit 1; print line}' "$tree/init.network") ||
        die 'Cannot locate the Alpine diskless switch_root hook.'
    awk -v hook="$switch_line" '
        NR==hook {
            print "if ! ("
            print "    set -e"
            print "    mkdir -p \"$sysroot/etc/local.d\" \"$sysroot/root\" \"$sysroot/etc/runlevels/default\" &&"
            print "    cp -p /etc/local.d/reinstall.start \"$sysroot/etc/local.d/\" &&"
            print "    cp -p /root/reinstall* \"$sysroot/root/\" &&"
            print "    ln -sfn /etc/init.d/local \"$sysroot/etc/runlevels/default/local\""
            print "); then"
            print "    echo \"[FAIL] Could not stage InstallNET in the Alpine RAM system.\" >&2"
            print "    recovery_shell"
            print "    exit 1"
            print "fi"
        }
        { print }
    ' "$tree/init.network" > "$tree/init.new"
    chmod --reference="$tree/init" "$tree/init.new"
    mv "$tree/init.new" "$tree/init"
    rm "$tree/init.network"
    bash -n "$tree/init"
    log ' OK ' 'Injected Alpine uplink and verified the diskless boot handoff.'
}

pack_initramfs() {
    local tree=$WORK_DIR/initramfs output=$WORK_DIR/initrd.img
    if [[ $AUTO_CONFIG == 0 ]]; then
        cp "$WORK_DIR/upstream.initrd" "$output"
        log ' OK ' 'Using the Debian initramfs for interactive installation.'
    else
        mkdir "$tree"
        (cd "$tree"; gzip -dc "$WORK_DIR/upstream.initrd" | cpio --extract --make-directories --preserve-modification-time --no-absolute-filenames --quiet)
        [[ -x $tree/init ]] || die 'The unpacked archive has no executable init.'
        log ' OK ' 'Unpacked installer initramfs.'
        if [[ $TARGET_OS == debian ]]; then
            mkdir -p "$tree/reinstall"
            generate_preseed > "$tree/preseed.cfg"
            generate_debian_disk_hook > "$tree/reinstall/storage.sh"
            generate_debian_network_hook > "$tree/reinstall/debian-network.sh"
            if debian_static_boot; then
                local postinst wrapped=0
                for postinst in "$tree/var/lib/dpkg/info/netcfg.postinst" "$tree/var/lib/dpkg/info/netcfg-static.postinst"; do
                    if [[ -f $postinst ]]; then
                        cat > "$postinst" <<'NETCFG_WRAP'
#!/bin/sh
set -eu
netcfg
/bin/sh /reinstall/debian-network.sh </dev/null >&2
NETCFG_WRAP
                        chmod 755 "$postinst"
                        wrapped=1
                    fi
                done
                (( wrapped == 1 )) || die 'Unsupported Debian installer initramfs: netcfg.postinst not found.'
            fi
            generate_target_config > "$tree/reinstall/reinstall-post.sh"
            bash -n "$tree/reinstall/reinstall-post.sh"
            log ' OK ' 'Generated Debian preseed and target configuration.'
        else
            inject_alpine "$tree"
        fi
        (cd "$tree"; find . -print0 | cpio --null --create --format=newc --quiet | gzip -1 > "$output")
    fi
    if [[ $FIRMWARE == 1 ]]; then
        cat "$WORK_DIR/firmware/firmware.cpio.gz" >> "$output"
        log ' OK ' 'Appended the verified Debian firmware archive.'
    fi
    [[ -s $WORK_DIR/vmlinuz && -s $output ]] || die 'A boot artifact is empty.'
    gzip -t "$output"
    log ' OK ' "Validated packaged initramfs ($(du -h "$output" | cut -f1))."
}

# GRUB transaction and loader export
target_kernel_flags() {
    local -a flags=()
    if [[ $UNITE == 1 ]]; then flags+=(net.ifnames=0 biosdevname=0); fi
    if [[ $ENABLE_IPV6 == 0 ]]; then flags+=(ipv6.disable=1); fi
    if [[ -n $CONSOLE ]]; then flags+=("console=$CONSOLE"); fi
    printf '%s' "${flags[*]}"
}

prepare_boot_args() {
    local flags
    flags=$(target_kernel_flags)
    if [[ $TARGET_OS == debian ]]; then
        if [[ $AUTO_CONFIG == 1 ]]; then BOOT_ARGS='auto=true priority=critical'; fi
        if [[ -n $flags ]]; then BOOT_ARGS+=" --- $flags"; fi
    else
        BOOT_ARGS="alpine_repo=$ALPINE_MAIN modloop=$MODLOOP_URL modules=loop,squashfs rootflags=size=90%"
        if [[ -n $flags ]]; then BOOT_ARGS+=" $flags"; fi
    fi
}

preflight_grub() {
    local executable secure_file
    [[ -f /boot/grub/grub.cfg && ! -L /boot/grub/grub.cfg ]] || die 'No regular GRUB configuration at /boot/grub/grub.cfg. Use --loader to export the artifacts.'
    for executable in grub-probe grub-mkrelpath grub-script-check grub-editenv; do
        command -v "$executable" >/dev/null || die "Missing $executable. Use the host GRUB tools or --loader."
    done
    if [[ $EFI == 1 && $TARGET_OS != debian ]]; then
        for secure_file in /sys/firmware/efi/efivars/SecureBoot-*; do
            [[ -r $secure_file ]] || continue
            [[ $(od -An -j4 -N1 -tu1 "$secure_file" | tr -d '[:space:]') != 1 ]] ||
                die 'UEFI Secure Boot blocks the Alpine netboot kernel.'
        done
    fi
    # A directory descriptor avoids a stale lock file and serializes runs that
    # would otherwise change the same boot artifacts or host swap path.
    exec {BOOT_LOCK_FD}</boot
    flock -n "$BOOT_LOCK_FD" || die 'Another InstallNET run is using /boot.'
}

transaction_start() {
    TRANSACTION_DEST=$1
    TRANSACTION_DIR=$(mktemp -d "$TRANSACTION_DEST/.installnet.XXXXXX")
}

validate_stage_target() {
    local path=$1
    [[ ! -L $path && ( ! -e $path || -f $path ) ]] || die "Refusing to replace a non-regular file: $path."
}

transaction_stage() {
    local relative=$1 path=$TRANSACTION_DEST/$1
    validate_stage_target "$path"
    if [[ -e $path ]]; then cp -p -- "$path" "$TRANSACTION_DIR/$relative.previous"; fi
    printf '%s\n' "$relative" >> "$TRANSACTION_DIR/files"
}

cleanup() {
    local status=$? relative rollback_failed=0
    trap - EXIT ERR
    trap '' INT TERM HUP
    set +e
    if [[ -n $TRANSACTION_DIR ]]; then
        if [[ $TRANSACTION_CHANGED == 1 ]]; then
            while IFS= read -r relative; do
                if [[ -e $TRANSACTION_DIR/$relative.previous ]]; then
                    mv -fT -- "$TRANSACTION_DIR/$relative.previous" "$TRANSACTION_DEST/$relative" || rollback_failed=1
                else
                    rm -f -- "$TRANSACTION_DEST/$relative" || rollback_failed=1
                fi
            done < "$TRANSACTION_DIR/files"
        fi
        if (( rollback_failed )); then
            log FAIL "Restoration was incomplete. Remaining copies are in $TRANSACTION_DIR." >&2
            status=1
        else
            rm -rf -- "$TRANSACTION_DIR" || status=1
        fi
    fi
    if [[ -n $WORK_DIR ]]; then rm -rf -- "$WORK_DIR" || status=1; fi
    if [[ $SWAP_OWNED == 1 ]]; then
        if ! awk -v path="$TEMP_SWAP" '$1==path{found=1} END{exit !found}' /proc/swaps || swapoff "$TEMP_SWAP"; then
            rm -f -- "$TEMP_SWAP" || status=1
        else
            log WARN "Could not deactivate temporary swap. Left $TEMP_SWAP active." >&2
            status=1
        fi
    fi
    exit "$status"
}

stage_boot_pair() {
    local kernel=$1 initrd=$2
    transaction_stage "$kernel"
    transaction_stage "$initrd"
    install -m 0600 "$WORK_DIR/vmlinuz" "$TRANSACTION_DIR/$kernel"
    install -m 0600 "$WORK_DIR/initrd.img" "$TRANSACTION_DIR/$initrd"
    cmp "$WORK_DIR/vmlinuz" "$TRANSACTION_DIR/$kernel"
    cmp "$WORK_DIR/initrd.img" "$TRANSACTION_DIR/$initrd"
    TRANSACTION_CHANGED=1
    mv -fT "$TRANSACTION_DIR/$kernel" "$TRANSACTION_DEST/$kernel"
    mv -fT "$TRANSACTION_DIR/$initrd" "$TRANSACTION_DEST/$initrd"
    log ' OK ' "Verified and published $kernel and $initrd."
}

export_loader() {
    local loader=$HOME/loader
    [[ ! -L $loader ]] || die 'The loader export directory must not be a symbolic link.'
    mkdir -p "$loader"
    exec {LOADER_LOCK_FD}<"$loader"
    flock -n "$LOADER_LOCK_FD" || die 'Another InstallNET run is exporting a loader here.'
    transaction_start "$loader"
    stage_boot_pair vmlinuz initrd.img
    sha256sum "$loader/vmlinuz" "$loader/initrd.img"
    TRANSACTION_CHANGED=0
}

generate_grub_config() {
    local original=$1 uuid=$2 prefix=$3 driver modules=$4 base
    base=$(awk '
        /^# BEGIN INSTALLNET$/ { if (active) exit 1; active=1; next }
        /^# END INSTALLNET$/ { if (!active) exit 1; active=0; next }
        !active { print }
        END{ if (active) exit 1 }
    ' "$original") || return 1
    printf '%s\n# BEGIN INSTALLNET\n' "$base"
    if ! grep -Eq '^[[:space:]]*set default="?\$\{?next_entry\}?"?[[:space:]]*$' <<< "$base"; then
        cat <<'GRUB'
if [ -s $prefix/grubenv ]; then
    load_env
    if [ -n "${next_entry}" ]; then
        set default="${next_entry}"
        set next_entry=
        save_env next_entry
        set timeout_style=menu
        set timeout=3
    fi
fi
GRUB
    fi
    printf 'menuentry "InstallNET - %s" --id %s {\n' "$TARGET_OS" "$INSTALLNET_ENTRY"
    for driver in $modules; do printf '    insmod %s\n' "$driver"; done
    printf '    search --no-floppy --fs-uuid --set=root %s\n' "$uuid"
    printf '    linux %s/vmlinuz.reinstall %s\n' "$prefix" "$BOOT_ARGS"
    printf '    initrd %s/initrd.img.reinstall\n}\n# END INSTALLNET\n' "$prefix"
}

install_grub_entry() {
    local config=/boot/grub/grub.cfg uuid prefix partmap filesystem abstraction modules backup staged_cfg staged_env need_bytes need_kb avail_kb path
    uuid=$(grub-probe -t fs_uuid /boot)
    filesystem=$(grub-probe -t fs /boot)
    partmap=$(grub-probe -t partmap /boot)
    abstraction=$(grub-probe -t abstraction /boot)
    prefix=$(grub-mkrelpath /boot)
    [[ $uuid =~ ^[A-Za-z0-9-]+$ && $prefix =~ ^/[A-Za-z0-9_/.-]*$ && $filesystem =~ ^[a-zA-Z0-9_]+$ ]] || die 'Cannot safely describe /boot to GRUB.'
    modules=$(printf '%s\n' "$partmap" | awk '{for(i=1;i<=NF;i++) if($i ~ /^[a-zA-Z0-9_]+$/) printf "part_%s ",$i}')
    [[ $abstraction =~ ^[a-zA-Z0-9_[:space:]]*$ ]] || die 'Unsupported GRUB device abstraction.'
    if [[ -n $abstraction ]]; then log WARN "GRUB boot storage uses $abstraction. Firmware or console access may be needed if GRUB cannot clear its one-time entry."; fi
    [[ $(stat -c %d /boot) == "$(stat -c %d /boot/grub)" ]] || die 'GRUB configuration and boot files must share a filesystem for an atomic install.'

    staged_cfg=$WORK_DIR/grub.cfg.staged
    generate_grub_config "$config" "$uuid" "${prefix%/}" "$abstraction $modules $filesystem" > "$staged_cfg"
    grub-script-check "$staged_cfg"
    grep -Fq -- "--id $INSTALLNET_ENTRY {" "$staged_cfg"
    [[ -w /boot && -w /boot/grub ]] || die '/boot and /boot/grub must be writable.'
    for path in "$config" /boot/grub/grubenv /boot/vmlinuz.reinstall /boot/initrd.img.reinstall; do
        validate_stage_target "$path"
    done
    staged_env=$WORK_DIR/grubenv.staged
    if [[ -f /boot/grub/grubenv ]]; then
        cp -p /boot/grub/grubenv "$staged_env"
    else
        grub-editenv "$staged_env" create
    fi
    grub-editenv "$staged_env" set "next_entry=$INSTALLNET_ENTRY"
    grub-editenv "$staged_env" list | grep -qx "next_entry=$INSTALLNET_ENTRY" || die 'GRUB did not save the one-time entry.'

    need_bytes=$(( $(stat -c %s "$WORK_DIR/vmlinuz") + $(stat -c %s "$WORK_DIR/initrd.img") + $(stat -c %s "$staged_cfg") + $(stat -c %s "$staged_env") + $(stat -c %s "$config") * 2 + 4096 ))
    for path in /boot/vmlinuz.reinstall /boot/initrd.img.reinstall /boot/grub/grubenv; do
        if [[ -f $path ]]; then
            need_bytes=$(( need_bytes + $(stat -c %s "$path") ))
        fi
    done
    need_kb=$(( (need_bytes + 1023) / 1024 + 16384 ))
    avail_kb=$(df -Pk /boot | awk 'NR==2 {print $4}')
    [[ $avail_kb =~ ^[0-9]+$ ]] && (( avail_kb >= need_kb )) || die "Insufficient free space on /boot (need at least $((need_kb / 1024)) MiB)."

    remove_aliyun_agents

    transaction_start /boot
    mkdir "$TRANSACTION_DIR/grub"
    transaction_stage grub/grub.cfg
    transaction_stage grub/grubenv
    cp "$staged_cfg" "$TRANSACTION_DIR/grub/grub.cfg"
    chmod --reference="$config" "$TRANSACTION_DIR/grub/grub.cfg"
    cp -p "$staged_env" "$TRANSACTION_DIR/grub/grubenv"
    backup=$config.reinstall.$(date +%Y%m%d%H%M%S).bak
    (set -o noclobber; cat "$TRANSACTION_DIR/grub/grub.cfg.previous" > "$backup") || die "Could not create GRUB backup $backup."
    log ' OK ' "Backed up GRUB to $backup."
    stage_boot_pair vmlinuz.reinstall initrd.img.reinstall
    mv -fT "$TRANSACTION_DIR/grub/grub.cfg" "$config"
    mv -fT "$TRANSACTION_DIR/grub/grubenv" /boot/grub/grubenv
    grub-script-check "$config"
    grub-editenv /boot/grub/grubenv list | grep -qx "next_entry=$INSTALLNET_ENTRY"
    sync
    TRANSACTION_CHANGED=0
    log ' OK ' "GRUB will select $INSTALLNET_ENTRY on the next boot."
}

# Main orchestration. Sourcing the file leaves the caller's shell options and
# traps untouched and exposes the functions for read-only checks.
main() {
    set +x
    set -Eeuo pipefail
    export LC_ALL=C
    umask 077
    trap 'printf "[FAIL] InstallNET stopped at line %s (exit %s).\n" "$LINENO" "$?" >&2' ERR
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    parse_cli "$@" || exit 2
    if [[ $HELP == 1 ]]; then usage; exit 0; fi

    stage 1 'Check host and boot prerequisites'
    check_host
    if [[ $LOADER == 0 ]]; then preflight_grub; fi
    stage 2 'Prepare host tools'
    install_dependencies
    WORK_DIR=$(mktemp -d /tmp/installnet.XXXXXX)
    ensure_temp_swap
    stage 3 'Detect network and target disks'
    if [[ $AUTO_CONFIG == 0 && $LOADER == 1 ]]; then
        detect_region
        log INFO "Interactive loader export skips host uplink probing (mirror region: $REGION)."
    else
        detect_network
    fi
    if [[ $AUTO_CONFIG == 1 ]]; then detect_disks; else log INFO 'Disk selection will be done in the interactive installer.'; fi
    detect_timezone
    prepare_credentials
    summary_row 'Target' "$TARGET_OS ${TARGET_VER_FULL:-custom} / $TARGET_ARCH"
    summary_row 'Target disks' "${TARGET_DISKS[*]:-interactive}"
    summary_row 'IPv4' "$MODE4 ${ADDRESSES4[*]} ${GATEWAY4:+via $GATEWAY4}"
    summary_row 'IPv6' "$MODE6 ${ADDRESSES6[*]} ${GATEWAY6:+via $GATEWAY6}"
    summary_row 'DNS servers' "$DNS4 $DNS6"
    summary_row 'Boot firmware' "$(if [[ $EFI == 1 ]]; then printf UEFI; else printf BIOS; fi)"
    if [[ $TARGET_OS != dd && $AUTO_CONFIG == 1 ]]; then
        summary_row 'Hostname / timezone' "$HOST_NAME / $TIME_ZONE"
        summary_row 'SSH port' "$SSH_PORT"
        summary_row 'SSH password allowed' "$SSH_PASSWORD"
        if [[ -n $SSH_KEY ]]; then summary_row 'SSH public key' 'configured'; fi
        if [[ -n $GENERATED_PASSWORD ]]; then summary_row 'Root password' 'generated; shown at successful exit'; fi
        summary_row 'Fail2ban / swap MB' "$FAIL2BAN / $SWAP_MB"
    fi

    stage 4 'Select and verify installer sources'
    if [[ $TARGET_OS == debian ]]; then fetch_debian; else fetch_alpine; fi
    prepare_boot_args
    stage 5 'Generate unattended configuration and pack the initramfs'
    pack_initramfs
    stage 6 'Publish boot artifacts'
    if [[ $LOADER == 1 ]]; then
        log INFO 'Loader export leaves host services untouched.'
        export_loader
    else
        install_grub_entry
    fi
    stage 7 'Show the prepared installation'
    if [[ $LOADER == 1 ]]; then
        log ' OK ' "Loader exported to $HOME/loader."
        summary_row 'Kernel arguments' "$BOOT_ARGS"
        if [[ -n $GENERATED_PASSWORD ]]; then summary_row 'Generated root password' "$GENERATED_PASSWORD"; fi
    else
        log ' OK ' 'Installation is staged. Reboot through GRUB to begin.'
        log WARN 'The installer will overwrite the selected disks. Use the console to monitor the installation.'
        if [[ -n $GENERATED_PASSWORD ]]; then summary_row 'Generated root password' "$GENERATED_PASSWORD"; fi
        if [[ -t 1 ]]; then
            printf '\n\033[1;33m================================================================\033[0m\n'
            printf '\033[1;33m>>> NEXT STEP: Run '\''reboot'\'' to start the installation. <<<\033[0m\n'
            printf '\033[1;33m================================================================\033[0m\n'
        else
            printf '\n================================================================\n'
            printf '>>> NEXT STEP: Run '\''reboot'\'' to start the installation. <<<\n'
            printf '================================================================\n'
        fi
    fi
    exit 0
}

if [[ "${INSTALLNET_SOURCE_ONLY:-0}" != "1" ]]; then main "$@"; fi
