#!/bin/bash

base_url="https://raw.githubusercontent.com/WhitewaterFoundry/pengwin-enterprise-rootfs-builds/main"
install_download() {
  local source="$1" destination="$2" content
  content="$(curl -fsSL "${base_url}/linux_files/${source}")" && [[ -n "${content}" ]] || return 1
  sudo mkdir -p "${destination%/*}" || return 1
  printf '%s\n' "${content}" | sudo sh -c '
    set -C
    umask 022
    exec 3>"$1" || exit 1
    trap '\''rm -f -- "$1"'\'' EXIT
    cat >&3 && chmod "$3" "$1" && mv -f -- "$1" "$2"
  ' sh "${destination}.new.$$" "${destination}" "${3:-644}"
}

if ! install_download upgrade.sh /usr/local/bin/upgrade.sh 755; then
  echo "Warning: could not download the upgrade script." >&2
fi

# Do not change above this line to avoid update errors

if [[ ! -L /usr/local/bin/update.sh ]]; then
  sudo ln -s /usr/local/bin/upgrade.sh /usr/local/bin/update.sh
fi

# WSL1's synthetic kernel release is available even when sudo resets WSL2.
is_wsl1() {
  local kernel_release
  kernel_release="$(uname -r)" || return 1
  [[ "${kernel_release,,}" =~ ^4\.4\.0-[0-9]+-microsoft$ ]]
}

is_wsl2() {
  local kernel_release
  kernel_release="$(uname -r)" || return 1
  kernel_release="${kernel_release,,}"
  [[ "${kernel_release}" == *microsoft-standard* || "${kernel_release}" == *microsoft*wsl2* ]]
}

invoking_user=""
if [[ "$(id -u)" == 0 ]]; then
  invoking_user="${1#--upgrade-user=}"
  if [[ "${1:-}" != --upgrade-user=* ]]; then
    invoking_user="${SUDO_USER:-}"
  fi
else
  invoking_user="$(id -un)"
fi
# Only carry a real non-root account through the WSL1 su fallback.
if [[ ! "${invoking_user}" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]*\$?$ ]] ||
   [[ "$(id -u "${invoking_user}" 2>/dev/null)" == 0 ]] ||
   ! id -u "${invoking_user}" >/dev/null 2>&1; then
  invoking_user=""
fi

# If WSL1 and fake sudo is installed, then execute the script with su.
if is_wsl1 && [[ "$(sudo id -u)" != 0 ]]; then
  if [[ -n "${invoking_user}" ]]; then
    su -c "/usr/local/bin/upgrade.sh --upgrade-user=${invoking_user}"
  else
    su -c /usr/local/bin/upgrade.sh
  fi
  exit $?
fi

echo -n -e '\033]9;4;3;100\033\\'

source /etc/os-release
version_major="${VERSION_ID%%.*}"

# EL7 uses yum; EL8 and later use DNF.
if [[ "${version_major}" == 7 ]]; then
  package_manager=yum
else
  package_manager=dnf
fi

is_echo_symlink() {
  local target
  [[ -L /usr/bin/systemd-sysusers ]] || return 1
  target="$(readlink /usr/bin/systemd-sysusers)" || return 1
  [[ "${target}" == echo || "${target}" == */echo ]]
}

fix_wsl1() {
  local sysusers=/usr/bin/systemd-sysusers
  is_wsl1 || return 0

  if [[ -f "${sysusers}" && ! -L "${sysusers}" ]]; then
    sudo mv -f "${sysusers}" "${sysusers}.org" || return 1
  fi
  if [[ ! -e "${sysusers}" && ! -L "${sysusers}" && -f "${sysusers}.org" ]]; then
    sudo ln -sT echo "${sysusers}" || return 1
  fi
}

restore_sysusers() {
  local package
  if is_wsl1 || ! is_echo_symlink; then
    return 0
  fi
  package="$(rpm -qf --qf '%{NAME}' /usr/bin/systemd-sysusers)" || return 1
  sudo "${package_manager}" -y upgrade "${package}" || return 1
  if is_echo_symlink; then
    sudo "${package_manager}" -y reinstall "${package}" || return 1
  fi
  [[ -f /usr/bin/systemd-sysusers && ! -L /usr/bin/systemd-sysusers ]] || return 1
  sudo rm -f /usr/bin/systemd-sysusers.org
}

package_transaction() {
  local action="$1" result
  shift
  local -a options=(-y)
  # Yum on EL7 does not support DNF's --nobest option.
  if is_wsl1 && [[ "${package_manager}" == dnf ]]; then
    options+=(--nobest)
  fi
  sudo "${package_manager}" "${options[@]}" "${action}" "$@"
  result=$?
  if ! fix_wsl1; then
    echo "Error: could not configure systemd-sysusers after ${action}." >&2
    exit 1
  fi
  return "${result}"
}

has_systemd_pam() {
  rpm -q --whatprovides /usr/lib64/security/pam_systemd.so >/dev/null 2>&1 ||
    rpm -q --whatprovides /usr/lib/security/pam_systemd.so >/dev/null 2>&1
}

has_system_bus_provider() {
  rpm -q dbus-broker >/dev/null 2>&1 ||
    rpm -q dbus-daemon >/dev/null 2>&1 ||
    { [[ "${version_major}" == 7 ]] && rpm -q dbus >/dev/null 2>&1; } ||
    rpm -q --whatprovides /usr/bin/dbus-daemon >/dev/null 2>&1 ||
    rpm -q --whatprovides /usr/bin/dbus-broker-launch >/dev/null 2>&1 ||
    command -v dbus-daemon >/dev/null 2>&1 ||
    command -v dbus-broker-launch >/dev/null 2>&1
}

ensure_wsl2_session_packages() {
  local pam_package bus_package
  is_wsl2 || return 0
  case "${version_major}" in
    7) pam_package=systemd-libs; bus_package=dbus ;;
    8|9|10) pam_package=systemd-pam; bus_package=dbus-daemon ;;
    *) return 0 ;;
  esac

  if ! has_systemd_pam; then
    if ! package_transaction install "${pam_package}" || ! has_systemd_pam; then
      echo "Error: could not install a systemd PAM provider (${pam_package})." >&2
      return 1
    fi
  fi
  if ! has_system_bus_provider; then
    if ! package_transaction install "${bus_package}" || ! has_system_bus_provider; then
      echo "Error: could not install a D-Bus system bus provider (${bus_package})." >&2
      return 1
    fi
  fi
}

has_version_lock() {
  local name="$1" line
  while IFS= read -r line; do
    # DNF4 lists NEVRA patterns, optionally with an epoch before the name.
    if [[ "${line}" =~ ^([0-9]+:)?(.+)-[^-]+-[^-]+\.[^.]+$ ]] &&
       [[ "${BASH_REMATCH[2]}" == "${name}" ]]; then
      return 0
    fi
  done <<<"$2"
  return 1
}

if ! restore_sysusers || ! fix_wsl1; then
  echo "Error: could not configure systemd-sysusers for this WSL version." >&2
  exit 1
fi

# DNF4 can otherwise select this protected package for autoremove.
if [[ "${version_major}" == 8 || "${version_major}" == 9 || "${version_major}" == 10 ]] &&
   rpm -q grub2-tools-minimal >/dev/null 2>&1; then
  sudo dnf mark install grub2-tools-minimal ||
    echo "Warning: could not mark grub2-tools-minimal as user-installed." >&2
fi

# Update Mesa using the Enterprise packages already provided by packagecloud.

declare -a mesa_version=('23.1.4-4_wsl' '25.2.7-4_wsl' '25.2.7-4_wsl')
declare -a llvm_version=('llvm-compat-libs-17.0.6' 'llvm-libs-21.1.8' 'llvm-libs-21.1.8')
declare -a target_version=('8' '9' '10')
declare -i length=${#mesa_version[@]}
declare -a mesa_lock_packages=(llvm-libs llvm-compat-libs mesa-dri-drivers mesa-libGL mesa-filesystem mesa-libglapi mesa-va-drivers mesa-vdpau-drivers mesa-libEGL mesa-libgbm mesa-libxatracker mesa-vulkan-drivers)

for ((i = 0; i < length; i++)); do

  if [[ "$(uname -m)" == x86_64 && "${version_major}" == "${target_version[i]}" ]]; then
    if ! package_transaction install 'dnf-command(versionlock)'; then
      echo "Error: could not install the DNF versionlock plugin." >&2
      exit 1
    fi
    if ! installed_mesa_info="$(rpm -qa --qf '%{VERSION}-%{RELEASE}\n' mesa-libGL)"; then
      echo "Error: could not query the installed Mesa packages." >&2
      exit 1
    fi
    if ! grep -Fq "${mesa_version[i]}" <<<"${installed_mesa_info}"; then
      if ! (set -o pipefail; curl -fsSL https://packagecloud.io/install/repositories/whitewaterfoundry/pengwin-enterprise/script.rpm.sh | sudo bash); then
        echo "Error: could not configure the Enterprise package repository." >&2
        exit 1
      fi
      fix_wsl1 || exit 1
      sudo dnf versionlock delete "${mesa_lock_packages[@]}"
      if ! package_transaction install --allowerasing --nogpgcheck "${llvm_version[i]}" mesa-dri-drivers-"${mesa_version[i]}".el"${target_version[i]}" mesa-libGL-"${mesa_version[i]}".el"${target_version[i]}" mesa-vdpau-drivers-"${mesa_version[i]}".el"${target_version[i]}" mesa-libEGL-"${mesa_version[i]}".el"${target_version[i]}" mesa-libgbm-"${mesa_version[i]}".el"${target_version[i]}" mesa-vulkan-drivers-"${mesa_version[i]}".el"${target_version[i]}" glx-utils libva; then
        echo "Error: could not install the Enterprise Mesa packages." >&2
        exit 1
      fi
      package_transaction install --allowerasing --nogpgcheck libva-utils || echo "Warning: could not install libva-utils." >&2
      package_transaction install --allowerasing --nogpgcheck mesa-libxatracker-"${mesa_version[i]}".el"${target_version[i]}" || echo "Warning: could not install mesa-libxatracker." >&2
      package_transaction install --allowerasing --nogpgcheck mesa-va-drivers-"${mesa_version[i]}".el"${target_version[i]}" || echo "Warning: could not install mesa-va-drivers." >&2
    fi

    # Optional Mesa components differ by EL release; lock only installed RPMs.
    if ! locks="$(sudo dnf versionlock list)"; then
      echo "Error: could not read DNF version locks." >&2
      exit 1
    fi
    for package in "${mesa_lock_packages[@]}"; do
      if rpm -q "${package}" >/dev/null 2>&1 && ! has_version_lock "${package}" "${locks}"; then
        if ! sudo dnf versionlock add "${package}"; then
          echo "Error: could not lock ${package}." >&2
          exit 1
        fi
      fi
    done
  fi
done

if [[ -n "${invoking_user}" ]]; then
  wsl_video_gid="$(getent group wsl-video | cut -d: -f3)"
  if [[ -z "${wsl_video_gid}" ]] && ! getent group 44 >/dev/null; then
    sudo /usr/sbin/groupadd -g 44 wsl-video || echo "Warning: could not create wsl-video." >&2
    wsl_video_gid="$(getent group wsl-video | cut -d: -f3)"
  elif [[ -z "${wsl_video_gid}" && "$(getent group 44 | cut -d: -f1)" != video ]]; then
    echo "Warning: GID 44 is already assigned to another group; skipping wsl-video." >&2
  fi
  if [[ "${wsl_video_gid}" == 44 ]]; then
    sudo /usr/sbin/usermod -aG wsl-video "${invoking_user}" || echo "Warning: could not add ${invoking_user} to wsl-video." >&2
  elif [[ -n "${wsl_video_gid}" ]]; then
    echo "Warning: wsl-video does not have GID 44; skipping it." >&2
  fi
  for group in video render; do
    if getent group "${group}" >/dev/null; then
      sudo /usr/sbin/usermod -aG "${group}" "${invoking_user}" || echo "Warning: could not add ${invoking_user} to ${group}." >&2
    fi
  done
else
  echo "No non-root invoking user; skipping video group membership changes." >&2
fi

if ! package_transaction update --nogpgcheck; then
  echo "Error: package update failed." >&2
  exit 1
fi

if ! ensure_wsl2_session_packages; then
  exit 1
fi

# Update the release and main startup script files
sudo curl -L -f "${base_url}/linux_files/00-wle.sh" -o /etc/profile.d/00-wle.sh
sudo curl -L -f "${base_url}/linux_files/bash-prompt-wsl.sh" -o /etc/profile.d/bash-prompt-wsl.sh

# Install the fish configuration even when fish is not currently installed.
install_download 00-wle.fish /etc/fish/conf.d/00-wle.fish ||
  echo "Warning: could not download or install the optional fish configuration." >&2
install_download desktop-setup.md /usr/share/doc/pengwin-enterprise/desktop-setup.md ||
  echo "Warning: could not download or install the desktop setup documentation." >&2

# Add local.conf to fonts
sudo mkdir -p /etc/fonts
sudo curl -L -f "${base_url}/linux_files/local.conf" -o /etc/fonts/local.conf

# Install additional scripts
sudo curl -L -f "${base_url}/linux_files/install-desktop.sh" -o /usr/local/bin/install-desktop.sh
sudo chmod +x /usr/local/bin/install-desktop.sh
install_download prepare-wsl-x11.sh /usr/local/libexec/pengwin-prepare-wsl-x11 755 ||
  echo "Warning: could not download the WSL X11 preparation helper; GNOME desktop setup may require a retry." >&2

# Install support for SystemD
sudo curl -L -f "${base_url}/linux_files/start-systemd.sudoers" -o /etc/sudoers.d/start-systemd
sudo curl -L -f "${base_url}/linux_files/start-systemd.sh" -o /usr/local/bin/start-systemd

# Configure vgem module loading
sudo curl -L -f "${base_url}/linux_files/pengwinenterprise-load-vgem-module.sudoers" -o /etc/sudoers.d/pengwinenterprise-load-vgem-module
sudo curl -L -f "${base_url}/linux_files/pengwinenterprise-load-vgem-module.sh" -o /usr/local/bin/pengwinenterprise-load-vgem-module
sudo chmod +x /usr/local/bin/pengwinenterprise-load-vgem-module

# Add create_userpath script
sudo curl -L -f "${base_url}/linux_files/create_userpath.sudoers" -o /etc/sudoers.d/create_userpath
sudo curl -L -f "${base_url}/linux_files/create_userpath.sh" -o /usr/local/bin/create_userpath
sudo chmod +x /usr/local/bin/create_userpath

# Remove conflicting services
if [ -f /etc/systemd/system/wsl2-xwayland.service ]; then
  sudo rm -f /etc/systemd/system/wsl2-xwayland.service
  sudo rm -f /etc/systemd/system/wsl2-xwayland.socket
  sudo rm -f /etc/systemd/system/sockets.target.wants/wsl2-xwayland.socket
fi

# Mask conflicting services
sudo ln -sf /dev/null /etc/systemd/system/systemd-resolved.service
sudo ln -sf /dev/null /etc/systemd/system/systemd-networkd.service
sudo ln -sf /dev/null /etc/systemd/system/systemd-tmpfiles-setup.service
sudo ln -sf /dev/null /etc/systemd/system/systemd-tmpfiles-clean.service
sudo ln -sf /dev/null /etc/systemd/system/systemd-tmpfiles-clean.timer
sudo ln -sf /dev/null /etc/systemd/system/systemd-tmpfiles-setup-dev-early.service
sudo ln -sf /dev/null /etc/systemd/system/systemd-tmpfiles-setup-dev.service
sudo ln -sf /dev/null /etc/systemd/system/tmp.mount
sudo ln -sf /dev/null /etc/systemd/system/NetworkManager.service
sudo ln -sf /dev/null /etc/systemd/system/NetworkManager-wait-online.service

if [[ ${VERSION_ID} == "7"* ]]; then
  sudo curl -L -f "${base_url}/linux_files/systemctl.py" -o /usr/bin/wslsystemctl
  sudo chmod +x /usr/bin/wslsystemctl
else
  sudo curl -L -f "${base_url}/linux_files/systemctl3.py" -o /usr/bin/wslsystemctl
  sudo curl -L -f "${base_url}/linux_files/journalctl3.py" -o /usr/bin/wsljournalctl

  sudo chmod +x /usr/bin/wslsystemctl
  sudo chmod +x /usr/bin/wsljournalctl
fi

sudo chmod u+x /usr/local/bin/start-systemd

echo -n -e '\033]9;4;0;100\033\\'
