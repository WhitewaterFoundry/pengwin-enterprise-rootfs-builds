#!/usr/bin/env fish

set -g systemd_saved_environment "$HOME/.systemd.env"
set -g SYSTEMD_PID (ps -C systemd -o pid= | head -n1)

function load_env_file --description 'Load selected quoted values from the saved WSL environment'
    set -l file "$argv[1]"
    if not test -f "$file"
        return
    end

    while read -l line
        set -l pair (string split -m1 '=' -- "$line")
        if test (count $pair) -ne 2
            continue
        end

        set -l key "$pair[1]"
        set -l value "$pair[2]"
        if not string match -qr '^[A-Za-z_][A-Za-z0-9_]*$' -- "$key"
            continue
        end
        if test (count $argv) -gt 1; and not contains -- "$key" $argv[2..-1]
            continue
        end

        set value (string trim --chars "'" -- "$value")
        if test "$key" = PATH
            set -gx PATH (string split : -- "$value")
        else
            set -gx "$key" "$value"
        end
    end < "$file"
end

function save_environment
    set -l saved_path (string join : -- $PATH)
    begin
        if test -n "$PATH"
            echo "PATH='$saved_path'"
        end
        if test -n "$WSL_DISTRO_NAME"
            echo "WSL_DISTRO_NAME='$WSL_DISTRO_NAME'"
        end
        if test -n "$WSL_INTEROP"
            echo "WSL_INTEROP='$WSL_INTEROP'"
        end
        if test -n "$WSL_SYSTEMD_EXECUTION_ARGS"
            echo "WSL_SYSTEMD_EXECUTION_ARGS='$WSL_SYSTEMD_EXECUTION_ARGS'"
        end
        if test -n "$PULSE_SERVER"
            echo "PULSE_SERVER='$PULSE_SERVER'"
        end
        if test -n "$WAYLAND_DISPLAY"
            echo "WAYLAND_DISPLAY='$WAYLAND_DISPLAY'"
        end
    end > "$systemd_saved_environment"
end

function setup_interop
    set -l previous "$WSL_INTEROP"
    set -l found
    if command -v cmd.exe >/dev/null 2>&1; and command -v timeout >/dev/null 2>&1
        for candidate in /run/WSL/1_interop "$previous" /run/WSL/*_interop
            test -S "$candidate"; or continue
            if env WSL_INTEROP="$candidate" timeout 3s cmd.exe /d /c exit 0 >/dev/null 2>&1
                set found "$candidate"
                break
            end
        end
    else
        # Without a Windows executable, socket liveness cannot be verified.
        for candidate in /run/WSL/1_interop "$previous"
            if test -S "$candidate"
                set found "$candidate"
                break
            end
        end
    end
    if test -n "$found"
        set -gx WSL_INTEROP "$found"
    else
        set -e WSL_INTEROP
    end
end

function define_xdg_environment
    if test -z "$XDG_DATA_HOME"
        set -gx XDG_DATA_HOME "$HOME/.local/share"
    end
    mkdir -p "$XDG_DATA_HOME" 2>/dev/null; or true

    if test -z "$XDG_CONFIG_HOME"
        set -gx XDG_CONFIG_HOME "$HOME/.config"
    end
    mkdir -p "$XDG_CONFIG_HOME" 2>/dev/null; or true

    if test -z "$XDG_STATE_HOME"
        set -gx XDG_STATE_HOME "$HOME/.local/state"
    end
    mkdir -p "$XDG_STATE_HOME" 2>/dev/null; or true

    if test -z "$XDG_CACHE_HOME"
        set -gx XDG_CACHE_HOME "$HOME/.cache"
    end
    mkdir -p "$XDG_CACHE_HOME" 2>/dev/null; or true

    if test -z "$XDG_DATA_DIRS"
        set -gx XDG_DATA_DIRS "/usr/local/share:/usr/share"
    end
    if test -z "$XDG_CONFIG_DIRS"
        set -gx XDG_CONFIG_DIRS "/etc/xdg"
    end
end

function is_gnome_wayland_session
    test "$XDG_SESSION_TYPE" = wayland; and test "$GDMSESSION" = gnome; and test -n "$WAYLAND_DISPLAY"; or return 1
    contains -- GNOME (string split : -- "$XDG_CURRENT_DESKTOP")
end

function setup_display
    if test -n "$GNOME_REMOTE_DESKTOP_SESSION"; or test -n "$KRDP_SESSION"; or is_gnome_wayland_session
        load_env_file "$systemd_saved_environment" PATH WSL_DISTRO_NAME WSL_INTEROP WSL_SYSTEMD_EXECUTION_ARGS
        if test -d /run/WSL
            setup_interop
        end
        if test -n "$WSL_INTEROP"
            set -gx WSL2 1
        end
        return
    end

    if test -n "$XRDP_SESSION"
        load_env_file "$systemd_saved_environment" PATH WSL_DISTRO_NAME WSL_INTEROP WSL_SYSTEMD_EXECUTION_ARGS
        if test -d /run/WSL
            setup_interop
        end
        if test -n "$WSL_INTEROP"
            set -gx WSL2 1
        end

        set -e WAYLAND_DISPLAY
        if test -z "$PULSE_SERVER"
            pulseaudio --enable-memfd=FALSE --disable-shm=TRUE --log-target=syslog --start >/dev/null 2>&1
        end
        return
    end

    if test -n "$SSH_CONNECTION"
        return
    end

    if test -n "$WSL_INTEROP"
        set -gx WSL2 1
        if test -n "$DISPLAY"
            set -l uid (id -u)
            set -l user_path "/run/user/$uid"
            if not test -d "$user_path"
                sudo /usr/local/bin/create_userpath "$uid" 2>/dev/null
            end
            if test -z "$SYSTEMD_PID"
                set -gx XDG_RUNTIME_DIR "$user_path"
            end

            set -l wslg_runtime_dir "/mnt/wslg/runtime-dir"
            ln -fs "$wslg_runtime_dir"/wayland-0 "$user_path"/ 2>/dev/null
            ln -fs "$wslg_runtime_dir"/wayland-0.lock "$user_path"/ 2>/dev/null

            set -l pulse_path "$user_path/pulse"
            set -l wslg_pulse_dir "$wslg_runtime_dir"/pulse
            if not test -d "$pulse_path"
                mkdir -p "$pulse_path" 2>/dev/null
                ln -fs "$wslg_pulse_dir"/native "$pulse_path"/ 2>/dev/null
                ln -fs "$wslg_pulse_dir"/pid "$pulse_path"/ 2>/dev/null
            else if test -S "$pulse_path/native"
                rm -f "$pulse_path/native" 2>/dev/null
                ln -fs "$wslg_pulse_dir"/native "$pulse_path"/ 2>/dev/null
            end
            return
        end

        if not command -v wslpath >/dev/null 2>&1
            return
        end
        set -l route_exec (wslpath 'C:\Windows\system32\route.exe')
        if command -v route.exe >/dev/null 2>&1
            set -l route_exec_path (command -v route.exe)
            set route_exec "$route_exec_path"
        end
        set -l wsl2_d_tmp (command "$route_exec" print 2>/dev/null | grep -a 0.0.0.0 | head -1 | awk '{print $4}')
        if test -n "$wsl2_d_tmp"
            set -gx DISPLAY "$wsl2_d_tmp":0
        else
            set wsl2_d_tmp (ip route | grep default | awk '{print $3; exit;}')
            set -gx DISPLAY "$wsl2_d_tmp":0
        end
    else
        set -gx DISPLAY localhost:0
        set -e WSL2
    end
end

function setup_dbus
    if not command -v dbus-launch >/dev/null
        return
    end
    if test -n "$DBUS_SESSION_BUS_ADDRESS"
        return
    end

    set -l dbus_env_dir "$XDG_RUNTIME_DIR"
    if test -z "$dbus_env_dir"
        set dbus_env_dir "$HOME/.cache"
    end
    mkdir -p "$dbus_env_dir" 2>/dev/null; or true

    set -l dbus_pid (pidof -s dbus-daemon)
    if test -z "$dbus_pid"
        set -l dbus_env (timeout 2s dbus-launch --auto-syntax); or return
        set -l addr (printf '%s\n' $dbus_env | sed -n 's/^DBUS_SESSION_BUS_ADDRESS='\''\(.*\)'\'';$/\1/p')
        set -l pid_val (printf '%s\n' $dbus_env | sed -n 's/^DBUS_SESSION_BUS_PID=\([0-9][0-9]*\);$/\1/p')
        if test -n "$addr"; and test -n "$pid_val"
            set -gx DBUS_SESSION_BUS_ADDRESS "$addr"
            set -gx DBUS_SESSION_BUS_PID "$pid_val"
            set -l dbus_env_file "$dbus_env_dir/dbus_env_$DBUS_SESSION_BUS_PID"
            printf "DBUS_SESSION_BUS_ADDRESS='%s'\n" "$DBUS_SESSION_BUS_ADDRESS" > "$dbus_env_file"
            printf "DBUS_SESSION_BUS_PID='%s'\n" "$DBUS_SESSION_BUS_PID" >> "$dbus_env_file"
            chmod 600 "$dbus_env_file" 2>/dev/null; or true
        end
    else
        set -l dbus_env_file "$dbus_env_dir/dbus_env_$dbus_pid"
        if test -f "$dbus_env_file"
            set -l addr (sed -n 's/^DBUS_SESSION_BUS_ADDRESS='\''\(.*\)'\''$/\1/p' "$dbus_env_file")
            set -l pid_val (sed -n 's/^DBUS_SESSION_BUS_PID='\''\([0-9][0-9]*\)'\''$/\1/p' "$dbus_env_file")
            if test -n "$addr"; and test -n "$pid_val"
                set -gx DBUS_SESSION_BUS_ADDRESS "$addr"
                set -gx DBUS_SESSION_BUS_PID "$pid_val"
            end
        end
    end
end

if not string match -qr '(^| )adm( |$)' (id -Gn); or not string match -qr '(^| )wheel( |$)' (id -Gn)
    return
end

define_xdg_environment
setup_display
if test -z "$SYSTEMD_PID"; and test -z "$DBUS_SESSION_BUS_ADDRESS"
    setup_dbus
end

set -gx NO_AT_BRIDGE 1
alias clear "clear -x"
alias ll "ls -al"
alias winget "powershell.exe winget"
alias wsl "wsl.exe"

if test -n "$WSL2"
    set -gx VDPAU_DRIVER d3d12
    set -gx LIBVA_DRIVER_NAME d3d12
    set -gx GALLIUM_DRIVER d3d12
    sudo /usr/local/bin/pengwinenterprise-load-vgem-module
end

if test -z "$XRDP_SESSION"; and test -z "$GNOME_REMOTE_DESKTOP_SESSION"; and test -z "$KRDP_SESSION"; and not is_gnome_wayland_session; and test -z "$SSH_CONNECTION"; and test -n "$WSL_INTEROP"
    save_environment
end

if test -z "$XRDP_SESSION"; and test -z "$GNOME_REMOTE_DESKTOP_SESSION"; and test -z "$KRDP_SESSION"; and not is_gnome_wayland_session; and test -z "$SSH_CONNECTION"; and test -n "$SYSTEMD_PID"; and test "$SYSTEMD_PID" -eq 1; and test -f "$systemd_saved_environment"; and test -n "$WSL_SYSTEMD_EXECUTION_ARGS"
    load_env_file "$systemd_saved_environment"
    setup_interop
end

define_xdg_environment

if test -z "$WIN_HOME"; and command -v cmd.exe >/dev/null 2>&1; and command -v wslpath >/dev/null 2>&1
    set -l wHomeWinPath (timeout 3s cmd.exe /d /c 'cd %SYSTEMDRIVE%\ && echo %HOMEDRIVE%%HOMEPATH%' 2>/dev/null | tr -d '\r')
    if test (string length "$wHomeWinPath") -le 3
        set wHomeWinPath (timeout 3s cmd.exe /d /c 'cd %SYSTEMDRIVE%\ && echo %USERPROFILE%' 2>/dev/null | tr -d '\r')
    end
    if test (string length "$wHomeWinPath") -gt 3
        set -gx WIN_HOME (wslpath -u "$wHomeWinPath")
        set -l win_home_lnk "$HOME/winhome"
        if test -n "$WIN_HOME"; and not test -e "$win_home_lnk"
            ln -sf "$WIN_HOME" "$win_home_lnk" >/dev/null 2>&1
        end
    end
end

function show_welcome_message
    status is-interactive; or return
    set -l welcome_marker "$HOME/.pengwin_enterprise_welcome_shown"
    set -l welcome_count 0
    if test -f "$welcome_marker"
        set welcome_count (string trim < "$welcome_marker")
        if not string match -qr '^[0-9]+$' -- "$welcome_count"
            set welcome_count 0
        end
        if test "$welcome_count" -ge 5
            return
        end
    end

    echo
    echo "Welcome to Pengwin Enterprise"
    echo
    echo " * Support: https://github.com/WhitewaterFoundry/pengwin-enterprise-rootfs-builds/issues"
    echo
    set welcome_count (math "$welcome_count + 1")
    echo "$welcome_count" > "$welcome_marker" 2>/dev/null; or true
end

show_welcome_message
