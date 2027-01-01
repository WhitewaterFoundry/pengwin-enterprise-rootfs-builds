#!/bin/bash
#
# install-desktop.sh - Pengwin Enterprise Desktop Setup Script
#
# This script provides an interactive setup for configuring a desktop environment
# in Pengwin Enterprise WSL distribution. It handles user input for hostname,
# RDP port, listen port, and desktop environment selection.
#
# Globals:
#   PENGWIN_SETUP_TITLE - Title for whiptail dialogs
#   NEWT_COLORS - Color scheme for newt/whiptail dialogs
# Arguments:
#   None
# Returns:
#   0 on success, 1 on error or user cancellation

set -euo pipefail

# Constants
readonly PENGWIN_SETUP_TITLE="Pengwin Setup"
readonly DEFAULT_HOSTNAME="pengwinent"
readonly DEFAULT_RDP_PORT="3396"
readonly DEFAULT_LISTEN_PORT="3346"
readonly DEFAULT_LOCALE="en_US.UTF-8"

# Color scheme for whiptail dialogs
export NEWT_COLORS='
    root=lightgray,black
    roottext=lightgray,black
    shadow=black,gray
    title=magenta,lightgray
    checkbox=lightgray,blue
    actcheckbox=lightgray,magenta
    emptyscale=lightgray,blue
    fullscale=lightgray,magenta
    button=lightgray,magenta
    actbutton=magenta,lightgray
    compactbutton=magenta,lightgray
    listbox=lightgray,blue
    actlistbox=lightgray,magenta
    sellistbox=lightgray,magenta
    actsellistbox=lightgray,magenta
'

# Get the primary IP address of the WSL instance
function get_wsl_ip_address() {
  local ip_address=""

  # Try to get IP from hostname -I first (most reliable)
  if command -v hostname >/dev/null 2>&1; then
    ip_address=$(hostname -I 2>/dev/null | awk '{print $1}' || true)
  fi

  # Fallback to ip route if hostname -I failed
  if [[ -z "${ip_address}" ]]; then
    ip_address=$(ip route get 8.8.8.8 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1)}' | head -1 || true)
  fi

  # Final fallback to parsing ip addr
  if [[ -z "${ip_address}" ]]; then
    ip_address=$(ip addr show 2>/dev/null | grep -E 'inet [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | grep -v '127.0.0.1' | awk '{print $2}' | cut -d'/' -f1 | head -1 || true)
  fi

  # Default if all methods fail
  if [[ -z "${ip_address}" ]]; then
    ip_address="<Unable to detect IP>"
  fi

  echo "${ip_address}"
}

# Display final configuration summary
function show_configuration_summary() {
  local hostname="${1}"
  local rdp_port="${2}"
  local listen_port="${3}"
  local desktop_choice="${4}"
  local ip_address="${5}"

  local summary_text=""
  summary_text+="Setup completed successfully!\n\n"
  summary_text+="CONFIGURATION SUMMARY:\n"
  summary_text+="=====================\n\n"
  summary_text+="Hostname: ${hostname}\n"
  summary_text+="Desktop Environment: ${desktop_choice}\n"
  summary_text+="RDP Port: ${rdp_port}\n"
  summary_text+="Session Manager Port: ${listen_port}\n"
  summary_text+="WSL IP Address: ${ip_address}\n\n"
  summary_text+="CONNECTION INFORMATION:\n"
  summary_text+="======================\n\n"
  summary_text+="Primary connection (using hostname):\n"
  summary_text+="  ${hostname}:${rdp_port}\n\n"
  summary_text+="Fallback connection (using IP address):\n"
  summary_text+="  ${ip_address}:${rdp_port}\n\n"
  summary_text+="Select Xvnc at the xrdp login screen and use your Linux credentials.\n"
  summary_text+="Hostname discovery via Avahi may require ${hostname}.local and mDNS support.\n"
  summary_text+="If hostname resolution fails, use the IP address.\n\n"
  summary_text+="Restart this WSL distribution to apply changes."

  whiptail --backtitle "${PENGWIN_SETUP_TITLE}" \
    --title "Setup Complete - Configuration Summary" \
    --msgbox "${summary_text}" 25 80
}

# Install required packages for the user interface
function install_ui_dependencies() {
  if ! sudo yum -y install newt ncurses dialog; then
    echo "Error: Failed to install UI dependencies" >&2
    return 1
  fi
}

# Get hostname from user input
function get_hostname_input() {
  local hostname
  if ! hostname=$(whiptail --backtitle "${PENGWIN_SETUP_TITLE}" \
    --title "Enter the desired hostname that will identify this distribution instead of IP address" \
    --inputbox "hostname: " 8 100 "${DEFAULT_HOSTNAME}" 3>&1 1>&2 2>&3); then
    echo "Error: Hostname input cancelled" >&2
    return 1
  fi

  if [[ ${#hostname} -gt 253 ]] ||
    ! [[ ${hostname} =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*$ ]]; then
    echo "Error: Invalid hostname" >&2
    return 1
  fi

  echo "${hostname}"
}

# Get RDP port from user input
function get_rdp_port_input() {
  local port
  if ! port=$(whiptail --backtitle "${PENGWIN_SETUP_TITLE}" \
    --title "Enter the desired RDP Port" \
    --inputbox "RDP Port: " 8 50 "${DEFAULT_RDP_PORT}" 3>&1 1>&2 2>&3); then
    echo "Error: RDP port input cancelled" >&2
    return 1
  fi

  if ! validate_port "${port}"; then
    echo "Error: RDP port must be between 1 and 65535" >&2
    return 1
  fi

  echo "$((10#${port}))"
}

# Get listen port from user input
function get_listen_port_input() {
  local listen_port
  if ! listen_port=$(whiptail --backtitle "${PENGWIN_SETUP_TITLE}" \
    --title "Enter the desired session manager Listen Port" \
    --inputbox "Listen Port: " 8 70 "${DEFAULT_LISTEN_PORT}" 3>&1 1>&2 2>&3); then
    echo "Error: Listen port input cancelled" >&2
    return 1
  fi

  if ! validate_port "${listen_port}"; then
    echo "Error: Listen port must be between 1 and 65535" >&2
    return 1
  fi

  echo "$((10#${listen_port}))"
}

function validate_port() {
  local port="${1}"
  [[ ${port} =~ ^[0-9]{1,5}$ ]] && (( 10#${port} >= 1 && 10#${port} <= 65535 ))
}

# Get desktop environment selection from user
function get_desktop_choice() {
  local desktop_choice
  if ! desktop_choice=$(whiptail --backtitle "${PENGWIN_SETUP_TITLE}" \
    --title "Desktop Selection" --radiolist --separate-output \
    "Choose your desired Desktop Environment\n[SPACE to select, ENTER to confirm]:" \
    12 45 2 \
    "GNOME" "GNOME Desktop Environment   " on \
    "Xfce" "XFCE 4 Desktop" off 3>&1 1>&2 2>&3); then
    echo "Error: Desktop selection cancelled" >&2
    return 1
  fi

  if [[ ${desktop_choice} != GNOME && ${desktop_choice} != Xfce ]]; then
    echo "Error: Invalid desktop environment selection" >&2
    return 1
  fi

  echo "${desktop_choice}"
}

# Source OS release information
function source_os_release() {
  if ! source /etc/os-release; then
    echo "Error: Failed to source /etc/os-release" >&2
    return 1
  fi
  local version_major="${VERSION_ID:-}"
  version_major="${version_major%%.*}"
  case "${version_major}" in
    7|8|9|10) ;;
    *)
      echo "Error: Unsupported Enterprise version: ${VERSION_ID:-unknown}" >&2
      return 1 ;;
  esac
}

# Install EPEL repository
function install_epel_repository() {
  local version_major
  version_major=$(echo "${VERSION_ID}" | cut -d '.' -f 1)

  if [[ ${version_major} == "10" ]]; then
    return 0
  fi

  if rpm -q epel-release >/dev/null 2>&1; then
    return 0
  fi

  if [[ ${version_major} == "7" ]]; then
    echo "Error: EPEL 7 is archived. Configure a suitable EPEL 7 repository before running this script." >&2
    return 1
  fi

  if ! sudo yum install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-${version_major}.noarch.rpm"; then
    echo "Error: Failed to install EPEL repository" >&2
    return 1
  fi
}

# WSLg mounts the X11 socket directory read-only; Xwayland needs its own socket.
function install_wsl_x11_service() {
  local helper_source="${BASH_SOURCE[0]%/*}/prepare-wsl-x11.sh"
  if [[ -f ${helper_source} ]]; then
    if ! sudo install -D -m 755 "${helper_source}" /usr/local/libexec/pengwin-prepare-wsl-x11; then
      echo "Error: Failed to install the WSL X11 preparation helper" >&2
      return 1
    fi
  elif [[ ! -x /usr/local/libexec/pengwin-prepare-wsl-x11 ]]; then
    echo "Error: The WSL X11 preparation helper is missing; update the distribution and retry." >&2
    return 1
  fi

  if ! sudo tee /etc/systemd/system/pengwin-wsl-x11.service >/dev/null <<'EOF'
[Unit]
Description=Prepare X11 socket directory for WSL headless sessions
After=local-fs.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/libexec/pengwin-prepare-wsl-x11

[Install]
WantedBy=multi-user.target
EOF
  then
    echo "Error: Failed to create the WSL X11 socket service" >&2
    return 1
  fi
  sudo systemctl enable pengwin-wsl-x11.service
}

# Configure the GNOME headless backend as the desktop user, using its user bus.
function configure_gnome_headless() {
  local hostname="$1" port="$2" user="$3"
  local bus="/run/user/$(id -u)/bus"
  local DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
  local XDG_RUNTIME_DIR="/run/user/$(id -u)"
  local config_home="${XDG_CONFIG_HOME:-${HOME}/.config}"
  local cert_dir="${XDG_DATA_HOME:-${HOME}/.local/share}/gnome-remote-desktop"
  local user_unit=/usr/lib/systemd/user/gnome-remote-desktop-headless.service
  local session_unit=/usr/lib/systemd/system/gnome-headless-session@.service
  local instance dropin status

  # RHEL's unit passes %i literally to gdm-new-session.
  if [[ ! ${user} =~ ^[a-zA-Z0-9_.-]+$ ]]; then
    echo "Error: The account name cannot be represented literally in the GDM service instance." >&2
    return 1
  fi
  if [[ ! -S ${bus} ]] || ! DBUS_SESSION_BUS_ADDRESS="unix:path=${bus}" systemctl --user show-environment >/dev/null; then
    echo "Error: A running systemd user manager and user D-Bus are required. Restart WSL with systemd enabled and rerun." >&2
    return 1
  fi
  if [[ ! -f ${user_unit} || ! -f ${session_unit} ]]; then
    echo "Error: GNOME headless service units are missing." >&2
    return 1
  fi
  if ! getent passwd gnome-remote-desktop >/dev/null; then
    echo "Error: The gnome-remote-desktop system account is missing; check the package installation." >&2
    return 1
  fi
  if [[ ! -t 0 || ! -t 1 ]]; then
    echo "Error: A terminal is required for secure RDP credential input." >&2
    return 1
  fi

  export DBUS_SESSION_BUS_ADDRESS XDG_RUNTIME_DIR
  mkdir -p "${cert_dir}" || return 1
  chmod 700 "${cert_dir}" || return 1
  if [[ ! -f ${cert_dir}/rdp-tls.crt && ! -f ${cert_dir}/rdp-tls.key ]]; then
    (umask 077; openssl req -new -newkey rsa:4096 -days 3650 -nodes -x509 \
      -subj "/CN=${hostname}" -keyout "${cert_dir}/rdp-tls.key" \
      -out "${cert_dir}/rdp-tls.crt" >/dev/null 2>&1) || {
        echo "Error: Failed to generate the RDP certificate; remove incomplete certificate files before retrying." >&2
        return 1
      }
  elif [[ ! -f ${cert_dir}/rdp-tls.crt || ! -f ${cert_dir}/rdp-tls.key ]]; then
    echo "Error: Incomplete RDP certificate/key pair in ${cert_dir}; restore or remove both files." >&2
    return 1
  fi
  chmod 600 "${cert_dir}/rdp-tls.key" || return 1

  grdctl --headless rdp set-port "${port}" &&
    grdctl --headless rdp disable-port-negotiation &&
    grdctl --headless rdp set-tls-cert "${cert_dir}/rdp-tls.crt" &&
    grdctl --headless rdp set-tls-key "${cert_dir}/rdp-tls.key" &&
    grdctl --headless rdp disable-view-only || return 1
  echo "Enter separate GNOME Remote Desktop credentials (password input is hidden)."
  grdctl --headless rdp set-credentials || return 1
  grdctl --headless rdp enable || return 1
  status=$(LC_ALL=C grdctl --headless status) || return 1
  if ! grep -Eq "^[[:space:]]*Port: ${port}$" <<<"${status}" ||
    ! grep -Eq '^[[:space:]]*Status: enabled$' <<<"${status}"; then
    echo "Error: GNOME Remote Desktop settings could not be verified." >&2
    return 1
  fi

  gsettings set org.gnome.desktop.session idle-delay 0 || return 1
  gsettings set org.gnome.desktop.screensaver lock-enabled false || return 1
  gsettings set org.gnome.settings-daemon.plugins.power sleep-inactive-ac-type nothing || return 1
  mkdir -p "${config_home}/systemd/user/gnome-session.target.wants" \
    "${config_home}/systemd/user/gnome-remote-desktop-headless.service.d" || return 1
  ln -sf "${user_unit}" "${config_home}/systemd/user/gnome-session.target.wants/" || return 1
  if ! cat >"${config_home}/systemd/user/gnome-remote-desktop-headless.service.d/wsl.conf" <<'EOF'
[Unit]
Requires=pipewire.service
After=pipewire.service

[Service]
Environment=VK_LOADER_DRIVERS_DISABLE=*dzn*
EOF
  then
    echo "Error: Failed to write the GNOME Remote Desktop WSL configuration." >&2
    return 1
  fi
  systemctl --user daemon-reload || return 1
  mkdir -p "${config_home}" || return 1
  printf 'yes\n' >"${config_home}/gnome-initial-setup-done" || return 1
  instance="${user}"
  dropin="/etc/systemd/system/gnome-headless-session@${instance}.service.d"
  sudo mkdir -p "${dropin}" /etc/systemd/system/multi-user.target.wants || return 1
  sudo tee "${dropin}/wsl.conf" >/dev/null <<'EOF' || return 1
[Unit]
After=systemd-user-sessions.service accounts-daemon.service pengwin-wsl-x11.service
Wants=accounts-daemon.service pengwin-wsl-x11.service
Requires=pengwin-wsl-x11.service

[Service]
Restart=always
RestartSec=5
EOF
  sudo ln -sf "${session_unit}" "/etc/systemd/system/multi-user.target.wants/gnome-headless-session@${instance}.service" || return 1
  sudo systemctl daemon-reload || return 1
}

function setup_el10_desktop() {
  local hostname="$1" rdp_port="$2" user
  user=$(id -un) || return 1
  if ! rpm -q epel-release >/dev/null 2>&1; then
    sudo yum install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-10.noarch.rpm" || return 1
  fi
  install_required_tools || return 1
  configure_wsl_settings "${hostname}" || return 1
  sudo yum -y install gdm gnome-session-wayland-session gnome-shell \
    gnome-settings-daemon gnome-remote-desktop accountsservice ptyxis \
    pipewire wireplumber openssl avahi xorg-x11-server-Xwayland || return 1
  install_wsl_x11_service || return 1
  sudo systemctl enable avahi-daemon || return 1
  configure_gnome_headless "${hostname}" "${rdp_port}" "${user}" || return 1
  local ip_address
  ip_address=$(get_wsl_ip_address)
  whiptail --backtitle "${PENGWIN_SETUP_TITLE}" --title "Setup Complete" \
    --msgbox "GNOME headless Wayland configured for ${user}.\n\nConnect to ${ip_address}:${rdp_port} using the separate RDP credentials. Verify the TLS certificate fingerprint before accepting it.\n\nRestart this WSL distribution manually." 13 78
}

function check_rdp_port_available() {
  local port="$1" listeners
  if ! listeners=$(ss -H -ltn "sport = :${port}"); then
    echo "Error: Cannot check whether TCP port ${port} is available." >&2
    return 1
  fi
  if [[ -n ${listeners} ]]; then
    echo "Error: TCP port ${port} is already in use; choose another RDP port." >&2
    return 1
  fi
}

# Install required tools
function install_required_tools() {
  if ! sudo yum -y install crudini; then
    echo "Error: Failed to install required tools" >&2
    return 1
  fi
}

# Configure WSL settings
function configure_wsl_settings() {
  local hostname="${1}"

  if [[ -z "${hostname}" ]]; then
    echo "Error: hostname parameter is required" >&2
    return 1
  fi

  # Set systemd=true in [boot] section
  if ! sudo crudini --set /etc/wsl.conf boot systemd true; then
    echo "Error: Failed to configure systemd in /etc/wsl.conf" >&2
    return 1
  fi

  # Set hostname in [network] section
  if ! sudo crudini --set /etc/wsl.conf network hostname "${hostname}"; then
    echo "Error: Failed to configure hostname in /etc/wsl.conf" >&2
    return 1
  fi
}

# Install desktop environment
function install_desktop_environment() {
  local desktop_choice="${1}"

  if [[ -z "${desktop_choice}" ]]; then
    echo "Error: desktop_choice parameter is required" >&2
    return 1
  fi

  echo "Installing ${desktop_choice} desktop environment..."

  if ! sudo yum -y group install "${desktop_choice}"; then
    echo "Error: Failed to install ${desktop_choice} desktop environment" >&2
    return 1
  fi
}

# Configure X session
function configure_x_session() {
  local desktop_choice="${1}"

  if [[ -z "${desktop_choice}" ]]; then
    echo "Error: desktop_choice parameter is required" >&2
    return 1
  fi

  local desktop_exec current_desktop desktop_session
  case "${desktop_choice}" in
    GNOME) desktop_exec=gnome-session; current_desktop=GNOME; desktop_session=gnome ;;
    Xfce) desktop_exec=startxfce4; current_desktop=XFCE; desktop_session=xfce ;;
    *) echo "Error: Unknown desktop environment: ${desktop_choice}" >&2; return 1 ;;
  esac

  local desktop_exec_path
  if ! desktop_exec_path=$(command -v "${desktop_exec}"); then
    echo "Error: Desktop executable not found: ${desktop_exec}" >&2
    return 1
  fi

  if ! command -v dbus-run-session >/dev/null 2>&1; then
    echo "Error: dbus-run-session is required for the desktop session" >&2
    return 1
  fi

  if ! cat > "${HOME}/.xsession" <<EOF
#!/bin/sh
unset DBUS_SESSION_BUS_ADDRESS SESSION_MANAGER WAYLAND_DISPLAY
export XDG_SESSION_TYPE=x11
export XDG_CURRENT_DESKTOP=${current_desktop}
export DESKTOP_SESSION=${desktop_session}
export GDK_BACKEND=x11
export QT_QPA_PLATFORM=xcb
exec dbus-run-session -- ${desktop_exec_path}
EOF
  then
    echo "Error: Failed to create .xsession file" >&2
    return 1
  fi

  if ! chmod +x "${HOME}/.xsession"; then
    echo "Error: Failed to make .xsession executable" >&2
    return 1
  fi
}

# Configure system locale
function configure_system_locale() {
  if ! sudo localectl set-locale "LANG=${DEFAULT_LOCALE}"; then
    echo "Error: Failed to set system locale" >&2
    return 1
  fi
}

# Install and configure RDP services
function install_rdp_services() {
  if ! sudo yum -y install xrdp avahi xorg-x11-xinit-session tigervnc-server dbus-x11; then
    echo "Error: Failed to install RDP services" >&2
    return 1
  fi

  if ! sudo systemctl enable xrdp; then
    echo "Error: Failed to enable xrdp service" >&2
    return 1
  fi

  if ! sudo systemctl enable avahi-daemon; then
    echo "Error: Failed to enable avahi-daemon service" >&2
    return 1
  fi
}

# Configure RDP settings
function configure_rdp_settings() {
  local rdp_port="${1}"
  local listen_port="${2}"

  if [[ -z "${rdp_port}" || -z "${listen_port}" ]]; then
    echo "Error: Both rdp_port and listen_port parameters are required" >&2
    return 1
  fi

  if ! validate_port "${rdp_port}" || ! validate_port "${listen_port}" ||
    (( 10#${rdp_port} == 10#${listen_port} )); then
    echo "Error: RDP and session manager ports must be valid and distinct" >&2
    return 1
  fi

  if ! sudo crudini --set /etc/xrdp/xrdp.ini Globals port "$((10#${rdp_port}))"; then
    echo "Error: Failed to configure RDP port" >&2
    return 1
  fi

  if ! sudo crudini --set /etc/xrdp/sesman.ini Globals ListenAddress 127.0.0.1 ||
    ! sudo crudini --set /etc/xrdp/sesman.ini Globals ListenPort "$((10#${listen_port}))"; then
    echo "Error: Failed to configure session manager listen port" >&2
    return 1
  fi
}

# Main setup function
function main() {
  echo "Starting Pengwin Enterprise Desktop Setup..."

  if [[ ${EUID} -eq 0 ]]; then
    echo "Error: Run as the regular desktop user, not root." >&2
    return 1
  fi
  if [[ -z "${WSL2:-}" ]] && ! grep -qi 'wsl2' /proc/sys/kernel/osrelease; then
    echo "Error: This setup requires WSL2 with systemd support." >&2
    return 1
  fi
  source_os_release || return 1

  # Install UI dependencies
  install_ui_dependencies || return 1

  # Get user inputs
  local hostname rdp_port listen_port desktop_choice
  hostname=$(get_hostname_input) || return 1
  rdp_port=$(get_rdp_port_input) || return 1
  if [[ ${VERSION_ID%%.*} == 10 ]]; then
    if (( rdp_port < 1024 )); then
      echo "Error: GNOME Remote Desktop requires an unprivileged port (1024-65535)." >&2
      return 1
    fi
    check_rdp_port_available "${rdp_port}" || return 1
    setup_el10_desktop "${hostname}" "${rdp_port}" || return 1
    echo "Setup completed. Restart this WSL distribution manually."
    return 0
  fi
  listen_port=$(get_listen_port_input) || return 1
  if (( rdp_port == listen_port )); then
    echo "Error: RDP and session manager ports must differ" >&2
    return 1
  fi
  desktop_choice=$(get_desktop_choice) || return 1

  echo "Configuration:"
  echo "  Hostname: ${hostname}"
  echo "  RDP Port: ${rdp_port}"
  echo "  Listen Port: ${listen_port}"
  echo "  Desktop: ${desktop_choice}"

  local systemd_pid
  systemd_pid="$(ps -C systemd -o pid= | head -n1 || true)"

  # Install and configure components
  install_epel_repository || return 1
  install_required_tools || return 1
  configure_wsl_settings "${hostname}" || return 1
  install_desktop_environment "${desktop_choice}" || return 1

  if [[ -n "${systemd_pid}" ]]; then
    configure_system_locale
  fi

  install_rdp_services || return 1
  configure_x_session "${desktop_choice}" || return 1
  configure_rdp_settings "${rdp_port}" "${listen_port}" || return 1

  # Get IP address for the summary
  local ip_address
  ip_address=$(get_wsl_ip_address)

  # Show final configuration summary
  show_configuration_summary "${hostname}" "${rdp_port}" "${listen_port}" "${desktop_choice}" "${ip_address}"

  echo "Setup completed successfully!"
  echo "Restart this WSL distribution manually to apply changes."
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
