#!/usr/bin/env bash
# Recupere les identifiants API generes dans la VM vers ./.proxmox.env (gitignore).
# Usage : ./scripts/get-api-env.sh && source .proxmox.env
set -euo pipefail
cd "$(dirname "$0")/.."
vagrant ssh -c "sudo cat /root/pve-api.env" 2>/dev/null | tr -d '\r' > .proxmox.env
chmod 600 .proxmox.env
grep -q PROXMOX_VE_API_TOKEN .proxmox.env || { echo "Echec de recuperation"; exit 1; }
echo "OK -> .proxmox.env  (charger avec : source .proxmox.env)"
