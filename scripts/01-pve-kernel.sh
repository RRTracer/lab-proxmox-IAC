#!/usr/bin/env bash
# Etape 1 : hostname/hosts, depot pve-no-subscription, noyau Proxmox.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

FQDN="${PVE_HOSTNAME}.${PVE_DOMAIN}"

# Proxmox exige que le hostname resolve vers l'IP de management (pas 127.0.1.1).
hostnamectl set-hostname "${PVE_HOSTNAME}"
sed -i "/[[:space:]]${PVE_HOSTNAME}\([[:space:]]\|\.\|$\)/d" /etc/hosts
echo "${PVE_IP} ${FQDN} ${PVE_HOSTNAME}" >> /etc/hosts

wget -qO /usr/share/keyrings/proxmox-archive-keyring.gpg \
  https://enterprise.proxmox.com/debian/proxmox-archive-keyring-trixie.gpg

cat > /etc/apt/sources.list.d/pve-install-repo.sources <<SRC
Types: deb
URIs: http://download.proxmox.com/debian/pve
Suites: trixie
Components: pve-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
SRC

# La box memorise un disque GRUB qui n'existe plus ici => grub-pc echoue en
# non-interactif. On lui donne le disque qui porte /boot.
BOOT_DISK=$(grub-probe -t disk /boot)
echo "grub-pc grub-pc/install_devices multiselect ${BOOT_DISK}" | debconf-set-selections

apt-get update
dpkg --configure -a   # reprise si un passage precedent a echoue
apt-get -y -o Dpkg::Options::=--force-confold full-upgrade
apt-get -y install proxmox-default-kernel
