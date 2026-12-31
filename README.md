# pengwin-enterprise-rootfs-builds

See [remote desktop setup](linux_files/desktop-setup.md) for supported
Enterprise versions, prerequisites, and connection instructions.

## Troubleshooting systemd and D-Bus

If WSL cannot start a systemd user session or `systemctl` cannot connect to
the bus, check the following inside the distribution:

```bash
ps -p 1 -o pid,comm,args
cat /etc/wsl.conf
ls -l /sbin/init /usr/lib/systemd/systemd /run/dbus/system_bus_socket
rpm -q systemd systemd-pam dbus dbus-broker dbus-daemon
journalctl -b -u dbus.socket -u dbus-broker.service -u dbus-daemon.service -u systemd-logind.service --no-pager
```

PID 1 should be `systemd`. If it is not, check for `[boot]` and
`systemd=true` in `/etc/wsl.conf`, then restart the distribution from
Windows using `wsl --terminate <distribution-name>`. A working system bus
and the `pam_systemd` module are needed for systemd login sessions. Package
names differ between Enterprise releases, so an absent `systemd-pam`,
`dbus-broker`, or `dbus-daemon` package does not by itself indicate a
problem. Check the journal for a missing or failed bus provider.

If PID 1 is still not systemd, inspect `readlink -f /sbin/init`,
`rpm -V systemd`, and `sudo journalctl -b --no-pager` for errors.
Review logs and configuration for private information before sharing them.
