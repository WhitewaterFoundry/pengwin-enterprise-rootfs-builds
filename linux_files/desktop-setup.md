# Pengwin Enterprise remote desktop

Run `install-desktop.sh` interactively as the Linux desktop user, not root,
with sudo access, on WSL 2. Configure Windows/network firewalls to restrict
access to the RDP port. The installer changes `/etc/wsl.conf`; back up custom
configuration before running it. Restart the distribution manually afterwards.

## Enterprise 10: GNOME headless Wayland

This is a GNOME Remote Desktop headless session, **not xrdp**. It was tested
on RHEL 10.3 WSL 2 using a local RDP client: authentication, desktop rendering,
terminal input, reconnection and an X11 application through Xwayland worked.
A Windows client and a full WSL restart have not been tested. RHEL 10 removes
Xorg; the enabled repositories on the test system did not provide xrdp or
`tigervnc-server`. The installer therefore offers only GNOME Wayland on
version 10. Xwayland remains available for individual X applications.

Prerequisites: an active RHEL subscription and enabled BaseOS, AppStream and
any repositories needed to resolve the listed GNOME packages and dependencies;
systemd and the invoking user's systemd/D-Bus manager must be running.
If necessary, first enable systemd in `/etc/wsl.conf`, restart WSL, and
rerun. Use the same HOME and XDG configuration/data directories for setup and
the GNOME login session; normally leave XDG overrides unset. Choose an unused
unprivileged TCP port (3396 may already be occupied). The availability check
is a snapshot, not a reservation. The script does not stop existing listeners.

The script installs GDM, the GNOME shell and settings daemon, GNOME Remote
Desktop, the Wayland session, AccountsService, Ptyxis (a terminal), OpenSSL,
Avahi, Xwayland, and their dependencies, rather than the full GNOME group.
Additional applications such as a file manager can be installed separately.
It enables a per-user
GDM headless session at `multi-user.target` and the GNOME user headless service.
The RHEL unit requires and starts `gdm.service`; the installer does not disable
it. Account names must contain only letters, digits, `_`, `.` or `-` so GDM
receives the literal name. The installer sets the chosen port
without port negotiation, creates a self-signed TLS certificate if needed,
and prompts in the terminal for **separate RDP credentials**. Do not use an
empty username or password; choose a strong unique password. Input is handled
by `grdctl` without password arguments or shell history. GNOME may store
headless credentials unencrypted in a user-private file when TPM storage is
unavailable; protect the Linux account and its home directory.

RHEL GDM starts the login through D-Bus, so environment variables set on
`gnome-headless-session@` do not reach the graphical session.
`GNOME_REMOTE_DESKTOP_SESSION` and `GSK_RENDERER=gl` are not currently
propagated to GNOME applications. The user systemd manager and D-Bus activation
environment are shared by all sessions of that user; setting them globally
would also affect unrelated user services or shells. Shell startup instead
recognizes the GDM GNOME Wayland environment and preserves its display
without declaring it remote. Processes with the same shared manager
environment cannot be distinguished this way. Test graphical applications
and renderer behavior on the actual machine.

For interop, shell startup prefers `/run/WSL/1_interop`, checks candidates by
running `cmd.exe` with a timeout when available, and avoids known-dead sockets.
If `cmd.exe` or `timeout` is unavailable, socket existence alone cannot prove
liveness. After installing updated shell startup files, test from a new remote
terminal with `printf '%s\n' "$WSL_INTEROP"` and `cmd.exe /d /c ver`; verify
`DISPLAY` and `WAYLAND_DISPLAY` remain the GNOME session values.

The script disables GNOME idle locking and AC idle sleep for this user, marks
GNOME initial setup complete, and configures WSL rendering workarounds. The
enabled `pengwin-wsl-x11.service` replaces WSLg's read-only `/tmp/.X11-unix`
mount with a writable directory and links the WSLg X0 socket when present:
this affects all users and may affect WSLg applications. It does not disable
other RDP services; avoid using the same port. GNOME settings may also affect
the user's other GNOME sessions depending on the installed GNOME version.
Existing custom files at these paths are overwritten; review/back them up:
`~/.config/gnome-initial-setup-done`,
`~/.config/systemd/user/gnome-remote-desktop-headless.service.d/wsl.conf`,
`/etc/systemd/system/pengwin-wsl-x11.service`, and
`/etc/systemd/system/gnome-headless-session@USER.service.d/wsl.conf`.

### Manual validation

1. As the desktop user, choose a free port, e.g. `ss -ltn | grep ':3397 '`
   (no output); replace 3397 below with the chosen port.
2. Run `bash linux_files/install-desktop.sh`. Enter hostname and port, then
   enter the RDP username and password at the terminal prompts.
3. From Windows, run `wsl.exe --terminate <distribution-name>`, then start
   that distribution again as the same Linux user. No automatic termination is
   performed by the script.
4. In Linux run `systemctl status gdm.service pengwin-wsl-x11.service
   "gnome-headless-session@$(id -un).service"`,
   `systemctl --user status gnome-remote-desktop-headless.service`,
   `grdctl --headless status`, and `ss -ltn | grep ':3397 '`. Check that
   services are active, RDP is enabled, and the selected port is listening.
   The status command does not need `--show-credentials`.
5. Get the WSL IP using `hostname -I`; obtain the certificate fingerprint
   with `openssl x509 -in "${XDG_DATA_HOME:-$HOME/.local/share}/gnome-remote-desktop/rdp-tls.crt" -noout -fingerprint -sha256`.
   Connect from a Windows RDP client to `IP:3397`, verify the certificate
   fingerprint using a trusted channel, and sign in with the RDP credentials.
6. In a terminal **inside the remote GNOME desktop**, run
   `echo "$XDG_SESSION_TYPE"` and confirm `wayland`. Exercise keyboard, mouse,
   an application, disconnect/reconnect, and a WSL restart.

If startup fails, inspect `journalctl -b -u pengwin-wsl-x11.service -u
"gnome-headless-session@$(id -un).service"` and
`journalctl --user -b -u gnome-remote-desktop-headless.service`. WSL networking,
firewall rules, certificate trust, GPU/renderer and coexistence with WSLg need
validation on the actual machine; installer completion alone does not ensure
that a connection will work.

## Enterprise 7–9: xrdp and Xvnc

The existing setup installs the selected GNOME or Xfce desktop and xrdp with
TigerVNC. Select **Xvnc** at the xrdp login screen and use Linux credentials.
Connect to the displayed IP and RDP port; mDNS clients may also resolve
`hostname.local`. The sesman port is bound to loopback.

The script replaces `~/.xsession`, changes xrdp configuration, and enables
xrdp and Avahi. Existing sessions or services may retain old settings until
restart. Package groups and availability vary by release and enabled
repositories; xrdp, crudini and Xfce typically require EPEL and CRB/CodeReady.
The script installs EPEL release for 8 and 9 if missing. EPEL 7 is archived:
configure an appropriate archived repository and install its release package
beforehand. Enterprise 7 is end-of-life; prefer supported systems. This
legacy path has not been tested on those releases.
