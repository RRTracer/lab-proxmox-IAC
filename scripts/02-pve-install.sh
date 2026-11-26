#!/usr/bin/env bash
# Etape 2 : paquets Proxmox VE, nettoyage, reseau vmbr0.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

uname -r | grep -q pve || { echo "ERREUR : le noyau PVE n'est pas demarre ($(uname -r))"; exit 1; }

echo "postfix postfix/main_mailer_type select Local only" | debconf-set-selections
echo "postfix postfix/mailname string ${PVE_HOSTNAME}.${PVE_DOMAIN}" | debconf-set-selections

apt-get -y -o Dpkg::Options::=--force-confold install proxmox-ve postfix open-iscsi chrony

# Noyau Debian et os-prober inutiles sur un hote PVE.
apt-get -y remove linux-image-amd64 'linux-image-6.*-amd64' os-prober || true
update-grub

# Depots "enterprise" ajoutes par l'installation => 401 sans abonnement.
for f in /etc/apt/sources.list.d/pve-enterprise.sources /etc/apt/sources.list.d/ceph.sources; do
  [ -f "$f" ] && { grep -q '^Enabled:' "$f" || echo "Enabled: false" >> "$f"; }
done

# Guest additions VirtualBox : non compilables pour le noyau PVE.
systemctl disable vboxadd.service vboxadd-service.service 2>/dev/null || true

# --- Reseau ---------------------------------------------------------------
# Carte NAT (Vagrant) = interface de la route par defaut.
NAT_IF=$(ip -o route show default | awk '{print $5; exit}')
# Carte host-only = celle qui porte la MAC fixee dans le Vagrantfile.
MAC=$(echo "${PVE_BRIDGE_MAC}" | tr 'A-F' 'a-f' | sed 's/../&:/g;s/:$//')
BR_IF=$(ip -o link | awk -v m="$MAC" '$0 ~ m {sub(":","",$2); print $2; exit}')
[ -n "$NAT_IF" ] && [ -n "$BR_IF" ] || { echo "ERREUR : interfaces introuvables"; ip -br link; exit 1; }
echo "NAT : ${NAT_IF} / bridge : ${BR_IF}"

# vmbr0 : management (API sur ${PVE_IP}) + reseau des VM imbriquees.
# Les VM sur vmbr0 sortent sur Internet via ce noeud (passerelle ${PVE_IP}, NAT).
cat > /etc/network/interfaces <<NET
auto lo
iface lo inet loopback

auto ${NAT_IF}
iface ${NAT_IF} inet dhcp

iface ${BR_IF} inet manual

auto vmbr0
iface vmbr0 inet static
    address ${PVE_IP}/24
    bridge-ports ${BR_IF}
    bridge-stp off
    bridge-fd 0
    post-up   echo 1 > /proc/sys/net/ipv4/ip_forward
    post-up   iptables -t nat -C POSTROUTING -s ${PVE_IP%.*}.0/24 -o ${NAT_IF} -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -s ${PVE_IP%.*}.0/24 -o ${NAT_IF} -j MASQUERADE
    post-down iptables -t nat -D POSTROUTING -s ${PVE_IP%.*}.0/24 -o ${NAT_IF} -j MASQUERADE

source /etc/network/interfaces.d/*
NET
mkdir -p /etc/network/interfaces.d
# Pas de "inet6 auto" (fichier d'origine de la box) : avec ifupdown2, dhclient -6
# attend un serveur DHCPv6 inexistant et bloque boot ET arret de la VM.
# sync : si l'arret traine, VirtualBox coupe la VM et on perdrait le fichier.
sync
