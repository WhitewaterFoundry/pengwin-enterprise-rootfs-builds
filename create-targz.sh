#!/bin/bash

set -e

if [[ ${USER} != "root" ]]; then
  echo "This script must be run with root"
  exit 1
fi

#declare variables
enterprise_version=7
origin_dir=$(pwd)
tmp_dir=${2:-$(mktemp -d)}
build_dir=${tmp_dir}/dist
dest_dir=${tmp_dir}/dest
install_iso=${tmp_dir}/install-sl${enterprise_version}.iso
install_tar_gz=${dest_dir}/install.tar.gz

echo "##[section] clean up"
rm -rf "${build_dir}"
rm -rf "${dest_dir}"

mkdir -p "${dest_dir}"
mkdir -p "${build_dir}"

#enterprise boot ISO
boot_iso="http://ftp1.scientificlinux.org/linux/scientific/obsolete/${enterprise_version}x/x86_64/os/images/boot.iso"

#enterprise Docker kickstart file
ks_file="https://raw.githubusercontent.com/WhitewaterFoundry/sig-cloud-instance-build/master/docker/sl-${enterprise_version}.ks"

#go to our temporary directory
cd "$tmp_dir"

echo "##[section] make sure we are up-to-date"
dnf -y update

echo "##[section] get livemedia-creator dependencies"
dnf -y install libvirt lorax virt-install libvirt-daemon-config-network libvirt-daemon-kvm libvirt-daemon-driver-qemu bc

#get anaconda dependencies
#dnf -y install anaconda anaconda-tui

echo "##[section] restart libvirtd for good measure"
systemctl restart libvirtd || echo "Running without SystemD"

echo "##[section] download enterprise boot ISO"
if [[ ! -f ${install_iso} ]]; then
  curl "${boot_iso}" -o "${install_iso}"
fi
echo "##[section] download enterprise Docker kickstart file"
curl -L -f $ks_file -o install.ks

rm -f "${install_tar_gz}"

echo "##[section] build intermediary rootfs tar"
processor_count=$(grep -c "processor.*:" /proc/cpuinfo)
ram=$(free -m | sed -n "sA\(Mem: *\)\([0-9]*\)\(.*\)A\2 * 0.75Ap" | bc -l | cut -d'.' -f1)
livemedia-creator --make-tar --iso="${install_iso}" --image-name=install.tar.gz --ks=install.ks --releasever "${enterprise_version}" --vcpus "${processor_count}" --ram=${ram} --compression gzip --tmp "${dest_dir}"
unset processor_count
unset ram

echo "##[section] open up the tar into our build directory"
tar -xf "${install_tar_gz}" -C "${build_dir}"

echo "##[section] copy some custom files into our build directory"
mkdir -p "${build_dir}"/var/lib/dbus

cp "${origin_dir}"/linux_files/wsl.conf "${build_dir}"/etc/wsl.conf
cp "${origin_dir}"/linux_files/wsl-distribution.conf "${build_dir}"/etc/wsl-distribution.conf
mkdir -p "${build_dir}"/etc/fonts
cp "${origin_dir}"/linux_files/local.conf "${build_dir}"/etc/fonts/local.conf
cp "${origin_dir}"/linux_files/DB_CONFIG "${build_dir}"/var/lib/rpm/
cp "${origin_dir}"/linux_files/00-wle.sh "${build_dir}"/etc/profile.d/
cp "${origin_dir}"/linux_files/bash-prompt-wsl.sh "${build_dir}"/etc/profile.d/
chmod a-x,a+r "${build_dir}"/etc/profile.d/00-wle.sh "${build_dir}"/etc/profile.d/bash-prompt-wsl.sh
mkdir -p "${build_dir}"/etc/fish/conf.d
cp "${origin_dir}"/linux_files/00-wle.fish "${build_dir}"/etc/fish/conf.d/
chmod a-x,a+r "${build_dir}"/etc/fish/conf.d/00-wle.fish

cp "${origin_dir}"/linux_files/upgrade.sh "${build_dir}"/usr/local/bin/upgrade.sh

cp "${origin_dir}"/linux_files/install-desktop.sh "${build_dir}"/usr/local/bin/install-desktop.sh
chmod +x "${build_dir}"/usr/local/bin/install-desktop.sh
mkdir -p "${build_dir}"/usr/local/libexec
cp "${origin_dir}"/linux_files/prepare-wsl-x11.sh "${build_dir}"/usr/local/libexec/pengwin-prepare-wsl-x11
chmod +x "${build_dir}"/usr/local/libexec/pengwin-prepare-wsl-x11
mkdir -p "${build_dir}"/usr/share/doc/pengwin-enterprise
cp "${origin_dir}"/linux_files/desktop-setup.md "${build_dir}"/usr/share/doc/pengwin-enterprise/

chmod +x "${build_dir}"/usr/local/bin/upgrade.sh
ln -s /usr/local/bin/upgrade.sh "${build_dir}"/usr/local/bin/update.sh

cp "${origin_dir}"/linux_files/start-systemd.sudoers "${build_dir}"/etc/sudoers.d/start-systemd
cp "${origin_dir}"/linux_files/start-systemd.sh "${build_dir}"/usr/local/bin/start-systemd
chmod +x "${build_dir}"/usr/local/bin/start-systemd

cp "${origin_dir}"/linux_files/pengwinenterprise-load-vgem-module.sudoers "${build_dir}"/etc/sudoers.d/pengwinenterprise-load-vgem-module
cp "${origin_dir}"/linux_files/pengwinenterprise-load-vgem-module.sh "${build_dir}"/usr/local/bin/pengwinenterprise-load-vgem-module
chmod +x "${build_dir}"/usr/local/bin/pengwinenterprise-load-vgem-module

cp "${origin_dir}"/linux_files/create_userpath.sudoers "${build_dir}"/etc/sudoers.d/create_userpath
cp "${origin_dir}"/linux_files/create_userpath.sh "${build_dir}"/usr/local/bin/create_userpath
chmod +x "${build_dir}"/usr/local/bin/create_userpath

mkdir -p "${build_dir}"/usr/lib/wsl
cp "${origin_dir}"/linux_files/oobe.sh "${build_dir}"/usr/lib/wsl/oobe.sh
chmod +x "${build_dir}"/usr/lib/wsl/oobe.sh

cp "${origin_dir}"/linux_files/pengwin-enterprise.ico "${build_dir}"/usr/lib/wsl/pengwin-enterprise.ico
cp "${origin_dir}"/linux_files/pengwin-enterprise.theme-dark.ico "${build_dir}"/usr/lib/wsl/pengwin-enterprise.theme-dark.ico
cp "${origin_dir}"/linux_files/terminal-profile.json "${build_dir}"/usr/lib/wsl/terminal-profile.json

#cp "${origin_dir}"/linux_files/wsl2-xwayland.service "${build_dir}"/etc/systemd/system/wsl2-xwayland.service
#cp "${origin_dir}"/linux_files/wsl2-xwayland.socket "${build_dir}"/etc/systemd/system/wsl2-xwayland.socket
#mkdir -p "${build_dir}"/etc/systemd/system/sockets.target.wants
#ln -sf ../wsl2-xwayland.socket "${build_dir}"/etc/systemd/system/sockets.target.wants/

cp "${origin_dir}"/linux_files/systemctl.py "${build_dir}"/usr/bin/wslsystemctl
chmod +x "${build_dir}"/usr/bin/wslsystemctl

echo "##[section] re-build our tar image"
cd "${build_dir}"
mkdir -p "${origin_dir}"/x64
tar --exclude='boot/*' --exclude=proc --exclude=dev --exclude=sys --exclude='var/cache/dnf/*' --numeric-owner --absolute-names -c ./* | gzip --best >"${origin_dir}"/x64/install.tar.gz

echo "##[section] go home"
cd "${origin_dir}"

