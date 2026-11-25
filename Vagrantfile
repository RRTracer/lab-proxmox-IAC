# -*- mode: ruby -*-
# vi: set ft=ruby :
#
# Lab Proxmox VE 9 (Debian 13 "trixie") virtualise dans VirtualBox.
# Objectif : exposer une API Proxmox fonctionnelle pour developper du Terraform.
#
# Tout est surchargeable par variables d'environnement, ex. :
#   PVE_MEMORY=10240 PVE_CPUS=6 vagrant up

PVE_IP           = ENV.fetch("PVE_IP", "192.168.56.20")
PVE_HOSTNAME     = ENV.fetch("PVE_HOSTNAME", "pve")
PVE_DOMAIN       = ENV.fetch("PVE_DOMAIN", "lab.local")
PVE_MEMORY       = ENV.fetch("PVE_MEMORY", "8192").to_i
PVE_CPUS         = ENV.fetch("PVE_CPUS", "4").to_i
PVE_DATA_DISK_GB = ENV.fetch("PVE_DATA_DISK_GB", "100").to_i  # alloue dynamiquement
PVE_ROOT_PASSWORD = ENV.fetch("PVE_ROOT_PASSWORD", "proxmox")

# MAC fixe de la carte host-only : permet au script de la retrouver sans
# dependre du nommage des interfaces (eth1, enp0s8...).
PVE_BRIDGE_MAC = "0800279E0A10"

DATA_DISK = File.join(__dir__, ".vagrant", "disks", "pve-data.vdi")

Vagrant.configure("2") do |config|
  config.vagrant.plugins = ["vagrant-reload"]

  config.vm.box      = "bento/debian-13"
  # Pas de config.vm.hostname : Vagrant remettrait "127.0.1.1 pve" dans
  # /etc/hosts a chaque boot, ce qui casse pve-cluster. Gere par 01-pve-kernel.sh.
  config.vm.boot_timeout = 600

  # Pas de dossier partage : les guest additions ne compilent pas sur le noyau PVE.
  config.vm.synced_folder ".", "/vagrant", disabled: true

  # NIC1 : NAT Vagrant (ssh + acces Internet).
  # NIC2 : host-only 192.168.56.0/24, configuree par nos scripts en vmbr0.
  config.vm.network "private_network",
    ip: PVE_IP,
    mac: PVE_BRIDGE_MAC,
    auto_config: false

  config.vm.provider "virtualbox" do |vb|
    vb.name   = "lab-proxmox"
    vb.memory = PVE_MEMORY
    vb.cpus   = PVE_CPUS

    # Virtualisation imbriquee (VT-x expose a la VM) => KVM dans Proxmox.
    vb.customize ["modifyvm", :id, "--nested-hw-virt", "on"]
    # Les VM imbriquees ont leurs propres MAC sur vmbr0 => mode promiscuite.
    vb.customize ["modifyvm", :id, "--nicpromisc2", "allow-all"]

    # Second disque pour le stockage LVM-thin des VM (local-lvm).
    unless File.exist?(DATA_DISK)
      vb.customize ["createmedium", "disk",
                    "--filename", DATA_DISK,
                    "--size", PVE_DATA_DISK_GB * 1024,
                    "--format", "VDI"]
    end
    vb.customize ["storageattach", :id,
                  "--storagectl", "SATA Controller",
                  "--port", 1, "--device", 0,
                  "--type", "hdd", "--medium", DATA_DISK]
  end

  env = {
    "PVE_IP"            => PVE_IP,
    "PVE_HOSTNAME"      => PVE_HOSTNAME,
    "PVE_DOMAIN"        => PVE_DOMAIN,
    "PVE_BRIDGE_MAC"    => PVE_BRIDGE_MAC,
    "PVE_ROOT_PASSWORD" => PVE_ROOT_PASSWORD,
  }

  # Cle SSH publique de l'hote => root@pve (utile au provider bpg/proxmox,
  # qui passe par SSH pour les snippets cloud-init et l'import de disques).
  pubkey = %w[id_ed25519.pub id_ecdsa.pub id_rsa.pub]
    .map { |k| File.expand_path("~/.ssh/#{k}") }
    .find { |p| File.exist?(p) }
  if pubkey
    config.vm.provision "pubkey", type: "file", source: pubkey, destination: "/home/vagrant/host_key.pub"  # pas /tmp : vide aux reboots
  end

  # Etape 1 : depots Proxmox + noyau PVE, puis reboot.
  config.vm.provision "pve-kernel",  type: "shell", path: "scripts/01-pve-kernel.sh",  env: env
  config.vm.provision "reboot-1",    type: "reload"
  # Etape 2 : paquets proxmox-ve + reseau vmbr0, puis reboot.
  config.vm.provision "pve-install", type: "shell", path: "scripts/02-pve-install.sh", env: env
  config.vm.provision "reboot-2",    type: "reload"
  # Etape 3 : stockage, utilisateur/jeton API pour Terraform.
  config.vm.provision "pve-config",  type: "shell", path: "scripts/03-pve-config.sh",  env: env
end
