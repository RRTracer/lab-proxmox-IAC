# Lab Proxmox & Infrastructure as Code

![IaC](https://img.shields.io/badge/IaC-Terraform-purple)
![Virtualisation](https://img.shields.io/badge/Virtualisation-Proxmox-orange)
![Vagrant](https://img.shields.io/badge/Local-Vagrant-blue)

Ce dépôt constitue un laboratoire personnel pour apprendre et développer des automatisations avec **Terraform** sur **Proxmox**.

L'objectif est de travailler sur du code Terraform avec une fausse API Proxmox locale fournie par une VM Vagrant, puis de réutiliser ce code sur une véritable infrastructure Proxmox.

> Ce projet n'a pas vocation à remplacer une infrastructure réelle. Il permet surtout de commencer à développer, tester et comprendre les fonctions Terraform sans serveur Proxmox disponible.

## Objectifs

- Apprendre les bases de Terraform.
- Comprendre l'utilisation du provider Proxmox.
- Développer les fichiers Terraform dans un environnement local.
- Simuler une API Proxmox avec Vagrant.
- Préparer une migration vers une vraie API Proxmox.
- Gérer des VM et des configurations de manière reproductible.
- Appliquer les principes d'Infrastructure as Code.

## Architecture

```text
                 ┌──────────────────────────────┐
                 │ Machine de développement     │
                 │                              │
                 │  Terraform + Provider       │
                 │             │                │
                 └─────────────┼────────────────┘
                               │ API HTTPS simulée
                               ▼
                 ┌──────────────────────────────┐
                 │ VM Vagrant                  │
                 │ Faux environnement Proxmox  │
                 └──────────────────────────────┘
                               │
                               │ Après validation
                               ▼
                 ┌──────────────────────────────┐
                 │ Serveur Proxmox réel        │
                 │ API Proxmox réelle          │
                 └──────────────────────────────┘
```

## Prérequis

### Logiciels

- [Terraform](https://developer.hashicorp.com/terraform)
- [Vagrant](https://www.vagrantup.com/)
- VirtualBox, Libvirt ou Hyper-V
- Git
- Un terminal Bash, Zsh ou PowerShell
- Optionnellement : [Packer](https://developer.hashicorp.com/packer)

### Vérifier les installations

```bash
terraform version
vagrant version
git --version
```

## Organisation du dépôt

Exemple d'arborescence :

```text
lab-proxmox-IAC/
├── README.md
├── Vagrantfile
├── ansible/
├── modules/
│   └── vm/
├── environments/
│   ├── local/
│   └── production/
├── main.tf
├── variables.tf
├── outputs.tf
├── providers.tf
├── terraform.tfvars.example
└── .gitignore
```

## Installation du labo

### 1. Cloner le dépôt

```bash
git clone https://example.com/lab-proxmox-IAC.git
cd lab-proxmox-IAC
```

### 2. Démarrer la VM Vagrant

```bash
vagrant up
```

### 3. Vérifier l'état de la VM

```bash
vagrant status
vagrant ssh
```

### 4. Initialiser Terraform

```bash
terraform init
```

## Configuration Terraform

### Exemple de provider

```hcl
terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.78"
    }
  }
}

provider "proxmox" {
  endpoint = var.proxmox_endpoint
  api_token = "${var.proxmox_token_id}=${var.proxmox_token_secret}"
  insecure = var.proxmox_insecure
}
```

### Exemple de variables

```hcl
variable "proxmox_endpoint" {
  description = "URL de l'API Proxmox"
  type        = string
}

variable "proxmox_token_id" {
  description = "Identifiant du jeton API"
  type        = string
  sensitive   = true
}

variable "proxmox_token_secret" {
  description = "Secret du jeton API"
  type        = string
  sensitive   = true
}

variable "proxmox_insecure" {
  description = "Autoriser les certificats non fiables"
  type        = bool
  default     = true
}
```

### Exemple de fichier `terraform.tfvars`

Ne jamais envoyer ce fichier sur Git :

```hcl
proxmox_endpoint     = "https://adresse-de-votre-proxmox:8006/"
proxmox_token_id     = "terraform@pve!terraform"
proxmox_token_secret = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"
proxmox_insecure     = true
```

Ajouter ce fichier dans `.gitignore` :

```gitignore
*.tfstate
*.tfstate.*
*.tfvars
.terraform/
crash.log
```

## Exemple de VM

```hcl
resource "proxmox_virtual_environment_vm" "debian_vm" {
  name      = "debian-test"
  node_name = "pve"

  clone {
    vm_id = 9000
  }

  cpu {
    cores = 2
  }

  memory {
    dedicated = 2048
  }

  network_device {
    bridge = "vmbr0"
  }
}
```

> Les champs disponibles peuvent varier selon la version du provider Proxmox utilisé. Toujours consulter sa documentation.

## Workflow Terraform

### Initialiser le projet

```bash
terraform init
```

### Vérifier le formatage

```bash
terraform fmt -recursive
```

### Valider la configuration

```bash
terraform validate
```

### Prévisualiser les modifications

```bash
terraform plan
```

### Appliquer la configuration

```bash
terraform apply
```

### Supprimer les ressources

```bash
terraform destroy
```

## Passage sur une vraie API Proxmox

Avant de passer au serveur réel :

1. Tester la configuration dans le laboratoire Vagrant.
2. Créer un utilisateur ou un jeton API dédié.
3. Limiter les droits du jeton au strict nécessaire.
4. Séparer les variables locales et de production.
5. Vérifier les noms des nœuds, bridges réseau et datastores.
6. Utiliser des templates existants sur Proxmox.
7. Exécuter `terraform plan` avant tout déploiement.
8. Sauvegarder ou versionner les fichiers d'état Terraform.

Exemple de structure par environnement :

```text
environments/
├── local/
│   ├── main.tf
│   ├── variables.tf
│   └── terraform.tfvars
└── production/
    ├── main.tf
    ├── variables.tf
    └── terraform.tfvars
```

## Sécurité

- Ne jamais publier de mot de passe ou de jeton API.
- Utiliser des variables sensibles.
- Préférer un jeton API à un mot de passe utilisateur.
- Séparer les permissions locales et de production.
- Ne pas accepter les certificats non fiables en production sans raison valable.
- Chiffrer les secrets avec Vault, SOPS ou un autre outil adapté.
- Sauvegarder régulièrement les fichiers d'état.

## Bonnes pratiques

- Préférer des modules réutilisables.
- Séparer les environnements.
- Utiliser des variables avec descriptions et types.
- Utiliser des noms de ressources cohérents.
- Ajouter des outputs utiles.
- Vérifier régulièrement `terraform fmt` et `terraform validate`.
- Utiliser un dépôt Git avec des commits atomiques.
- Ne jamais modifier directement l'infrastructure depuis l'interface graphique.

## Pistes d'amélioration

- [ ] Provisionner une VM Vagrant avec une API simulée.
- [ ] Ajouter un service mock HTTP.
- [ ] Tester les ressources VM avec Terraform.
- [ ] Ajouter Ansible pour la configuration des VM.
- [ ] Ajouter un template Debian ou Ubuntu.
- [ ] Utiliser Packer pour créer des templates Proxmox.
- [ ] Ajouter un backend distant pour Terraform.
- [ ] Mettre en place des pipelines CI/CD.
- [ ] Ajouter des tests automatisés.
- [ ] Ajouter des environnements de développement, staging et production.
- [ ] Migrer progressivement vers l'API Proxmox réelle.

## Licence

À définir selon les besoins du projet.

## Ressources

- [Documentation Terraform](https://developer.hashicorp.com/terraform/docs)
- [Documentation du provider bpg/proxmox](https://registry.terraform.io/providers/bpg/proxmox/latest/docs)
- [Documentation Proxmox VE](https://pve.proxmox.com/pve-docs/)
- [Documentation Vagrant](https://developer.hashicorp.com/vagrant/docs)
- [Documentation Ansible](https://docs.ansible.com/)
