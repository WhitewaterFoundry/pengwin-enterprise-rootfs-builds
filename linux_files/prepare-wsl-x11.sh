#!/bin/sh
set -eu

socket_dir=/tmp/.X11-unix

fail() {
  echo "Error: $*" >&2
  exit 1
}

metadata=$(LC_ALL=C stat -c '%F %u %a' /tmp) ||
  fail "could not inspect /tmp"
[ "${metadata}" = "directory 0 1777" ] ||
  fail "/tmp must be a root-owned directory with mode 1777"

if [ -L "${socket_dir}" ]; then
  fail "${socket_dir} must not be a symbolic link"
fi

if [ ! -e "${socket_dir}" ]; then
  if ! mkdir -m 1777 -- "${socket_dir}" && [ ! -e "${socket_dir}" ]; then
    fail "could not create ${socket_dir}"
  fi
fi

validate_socket_dir() {
  metadata=$(LC_ALL=C stat -c '%F %u' -- "${socket_dir}") || return 1
  [ "${metadata}" = "directory 0" ]
}

validate_socket_dir || fail "${socket_dir} must be a root-owned directory"

if mountpoint -q -- "${socket_dir}"; then
  umount -l -- "${socket_dir}" ||
    fail "could not detach the WSLg X11 socket mount"
fi

validate_socket_dir || fail "${socket_dir} changed or has unexpected ownership"
chmod 1777 -- "${socket_dir}" ||
  fail "could not set permissions on ${socket_dir}"

if [ -S /mnt/wslg/.X11-unix/X0 ] &&
  [ ! -e "${socket_dir}/X0" ] &&
  [ ! -L "${socket_dir}/X0" ]; then
  ln -s /mnt/wslg/.X11-unix/X0 "${socket_dir}/X0"
fi
