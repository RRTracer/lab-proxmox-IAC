#!/usr/bin/env bash
# Etape 3 : stockage, acces root, utilisateur + jeton API pour Terraform.
# Idempotent : peut etre rejoue avec `vagrant provision --provision-with pve-config`.
set -euo pipefail

# --- Acces root (UI web root@pam + SSH pour le provider bpg) ---------------
echo "root:${PVE_ROOT_PASSWORD}" | chpasswd
cat > /etc/ssh/sshd_config.d/10-lab.conf <<SSH
PermitRootLogin yes
PasswordAuthentication yes
SSH
systemctl reload ssh
if [ -f /home/vagrant/host_key.pub ]; then
  install -d -m 700 /root/.ssh
  touch /root/.ssh/authorized_keys
  grep -qxF "$(cat /home/vagrant/host_key.pub)" /root/.ssh/authorized_keys || cat /home/vagrant/host_key.pub >> /root/.ssh/authorized_keys
fi

# --- Stockage ---------------------------------------------------------------
# "local" (dossier) : ISO, templates, snippets cloud-init, import de disques.
pvesm set local --content iso,vztmpl,backup,snippets,import

# "local-lvm" : LVM-thin sur le second disque (disques des VM / CT).
if ! pvesm status | awk '{print $1}' | grep -qx local-lvm; then
  DATA_DISK=""
  for d in $(lsblk -dnpo NAME,TYPE | awk '$2=="disk"{print $1}'); do
    # disque vierge : pas de partition, pas de signature
    if [ "$(lsblk -n "$d" | wc -l)" -eq 1 ] && [ -z "$(blkid -p "$d" 2>/dev/null)" ]; then
      DATA_DISK="$d"; break
    fi
  done
  [ -n "$DATA_DISK" ] || { echo "ERREUR : second disque introuvable"; lsblk; exit 1; }
  echo "Disque de donnees : ${DATA_DISK}"
  pvcreate "$DATA_DISK"
  vgcreate pve-data "$DATA_DISK"
  lvcreate -l 95%FREE --thinpool data pve-data
  pvesm add lvmthin local-lvm --vgname pve-data --thinpool data --content images,rootdir
fi

# --- Utilisateur + jeton API Terraform ---------------------------------------
# Lab : role Administrator sur / . En prod, restreindre les privileges.
pveum user list --output-format json | grep -q '"terraform@pve"' || \
  pveum user add terraform@pve --comment "Terraform (lab)"
pveum acl modify / --users terraform@pve --roles Administrator

# Le secret n'est affiche qu'a la creation => on recree le jeton a chaque passage.
pveum user token remove terraform@pve terraform 2>/dev/null || true
SECRET=$(pveum user token add terraform@pve terraform --privsep 0 --output-format json \
  | python3 -c 'import sys,json; print(json.load(sys.stdin)["value"])')

umask 077
cat > /root/pve-api.env <<ENV
# Genere par 03-pve-config.sh - variables lues par le provider bpg/proxmox
export PROXMOX_VE_ENDPOINT="https://${PVE_IP}:8006/"
export PROXMOX_VE_API_TOKEN="terraform@pve!terraform=${SECRET}"
export PROXMOX_VE_INSECURE="true"
export PROXMOX_VE_SSH_USERNAME="root"
export PROXMOX_VE_SSH_PASSWORD="${PVE_ROOT_PASSWORD}"
ENV

# --- Verification --------------------------------------------------------
curl -sfk -H "Authorization: PVEAPIToken=terraform@pve!terraform=${SECRET}" \
  "https://127.0.0.1:8006/api2/json/version" && echo
echo "KVM : $(test -e /dev/kvm && echo disponible || echo ABSENT - verifier nested-hw-virt)"
echo
echo "=== Proxmox pret : https://${PVE_IP}:8006  (root / mot de passe PVE_ROOT_PASSWORD, realm PAM)"
echo "=== Recuperer les variables API : ./scripts/get-api-env.sh"
