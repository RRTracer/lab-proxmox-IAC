# 5. Première VM cloud-init avec Terraform

## Ce que tu vas apprendre

- Traduire en Terraform ce que tu as fait à la main au chapitre 4.
- Écrire une ressource avec beaucoup de blocs imbriqués sans te perdre.
- Utiliser une ressource dans une autre (le graphe de dépendances).
- Lire des fichiers locaux avec `file()`.

Prérequis : chapitres 2 (les IP calculées dans `locals`), 3 (l'image téléchargée) et 4.

## Comprendre

### 1. Du manuel à Terraform : la table de traduction

C'est exactement la VM du chapitre 4. Chaque option `qm` a son équivalent :

| Chapitre 4 (`qm`) | Terraform (`proxmox_virtual_environment_vm`) |
|-------------------|-----------------------------------------------|
| `qm create 8000` | `vm_id = 8000` (ou rien : Proxmox prend le premier libre) |
| `--name ci-manuel` | `name = "..."` |
| `--memory 1024` | bloc `memory { dedicated = 1024 }` |
| `--cores 1` | bloc `cpu { cores = 1 }` |
| `--ostype l26` | bloc `operating_system { type = "l26" }` |
| `--net0 virtio,bridge=vmbr0` | bloc `network_device { bridge = "vmbr0" }` |
| `--scsi0 local-lvm:0,import-from=local:import/...` + `resize 10G` | bloc `disk { datastore_id, interface = "scsi0", import_from, size = 10 }` |
| `--serial0 socket` | bloc `serial_device {}` (vide = valeurs par défaut) |
| `--ide2 local-lvm:cloudinit` | bloc `initialization { datastore_id = "local-lvm" }` |
| `--ipconfig0 ip=.../24,gw=...` | `initialization { ip_config { ipv4 { address, gateway } } }` |
| `--nameserver 1.1.1.1` | `initialization { dns { servers = [...] } }` |
| `--ciuser admin --sshkeys ...` | `initialization { user_account { username, keys } }` |
| `qm start` | rien : `started = true` par défaut |

Garde ce tableau sous les yeux pendant l'exercice.

### 2. Les blocs imbriqués

Le bloc `initialization` contient des blocs qui contiennent des blocs. Écris-le comme
un arbre, avec une indentation propre (`terraform fmt` t'aidera) :

```text
initialization
├── datastore_id            (où créer le CD cloud-init)
├── ip_config
│   └── ipv4
│       ├── address         "192.168.56.100/24"  ← avec le /masque !
│       └── gateway
├── dns
│   └── servers             liste de strings
└── user_account
    ├── username
    └── keys                liste de strings (les clés SSH)
```

### 3. Le graphe de dépendances

Dans le bloc `disk`, `import_from` attend l'**ID** de l'image. Tu ne l'écris pas en dur :
tu fais **référence** à ta ressource du chapitre 3 (`proxmox_download_file.debian.id`).

Avantages :
- Terraform comprend qu'il doit avoir l'image **avant** de créer la VM ;
- si tu renommes le fichier un jour, la VM suit automatiquement.

```bash
terraform graph | grep -v "^$"      # affiche les liens entre les ressources
```

### 4. Lire ta clé SSH : `file()` et `trimspace()`

```hcl
file("~/.ssh/id_ed25519.pub")              # lit le fichier (le ~ est accepté)
trimspace(file("~/.ssh/id_ed25519.pub"))   # enlève le retour à la ligne final
```

Teste-les dans `terraform console`. Le `trimspace` évite une clé avec un `\n` parasite.
Une clé **publique** n'est pas un secret : la lire dans le code ne pose pas de problème.

### 5. Le piège de l'agent QEMU

L'**agent QEMU** est un petit service dans la VM qui permet à Proxmox de connaître ses IP,
de l'arrêter proprement, etc. Le provider s'en sert pour remplir l'attribut
`ipv4_addresses`.

Si tu écris `agent { enabled = true }` alors que le paquet `qemu-guest-agent` n'est
**pas** installé dans la VM, le provider attend une réponse qui n'arrive jamais : ton
`apply` reste bloqué (15 minutes par défaut) puis échoue. Or l'image `genericcloud` de
Debian **ne contient pas l'agent** (tu l'as vu au chapitre 4 : `inactive`).

Pour ce chapitre : `agent { enabled = false }`. Conséquence : `ipv4_addresses` reste vide.
Ton output d'IP utilisera donc ton `local`. On installera l'agent au chapitre 6.

### 6. Accélérer le premier boot

Tu as vu `package_upgrade: true` au chapitre 4 : Proxmox ajoute une mise à jour complète
au premier boot. Dans un lab, ça ralentit tout. Le bloc `initialization` a un argument
`upgrade` pour la désactiver. En prod, à toi de choisir (sécurité contre rapidité).

## Pas à pas

### Étape 1 : préparer les valeurs

Vérifie dans `terraform console` que tu as bien :
- `local.vm_ips[0]` → `"192.168.56.100"` ;
- `var.lab_network.gateway` → `"192.168.56.20"` ;
- `proxmox_download_file.debian.id` → `"local:import/debian-13-genericcloud-amd64.qcow2"` ;
- `trimspace(file("~/.ssh/id_ed25519.pub"))` → ta clé.

### Étape 2 : le squelette de la VM

Dans un nouveau fichier `vm.tf`, crée une ressource `proxmox_virtual_environment_vm`
nommée `test` avec seulement : `name = "vm-test-01"`, `node_name`, `cpu`, `memory`,
`operating_system`, `agent { enabled = false }`, `serial_device {}`.

Lance `terraform validate`. **Ne fais pas encore d'apply.**

### Étape 3 : le disque et le réseau

Ajoute le bloc `disk` (importé depuis l'image, 10 Go, sur `local-lvm`, interface `scsi0`)
et le bloc `network_device` sur `vmbr0`.

`terraform validate`, puis `terraform plan`.

**Tu dois voir :** `1 to add` ; dans le détail, ton disque avec `import_from` et ton `network_device`.

### Étape 4 : cloud-init

Ajoute le bloc `initialization` complet : `datastore_id`, IP (premier élément de ta liste
d'IP + `/24`), passerelle, DNS `1.1.1.1`, utilisateur `admin` avec ta clé, et
`upgrade = false`.

> 💡 Ton local `vm_ips` contient des IP **sans** masque (`192.168.56.100`). Il faut
> construire `"192.168.56.100/24"`. Une interpolation `"${...}/24"` fait l'affaire.
> Mieux : récupère le `24` depuis le CIDR, avec `split()` (vu au chapitre 2).

### Étape 5 : l'output et l'apply

Ajoute un output `vm_test_ip` (depuis ton local, pas depuis la VM). Puis `terraform apply`.

**Tu dois voir :** `Creation complete after ~10s [id=100]` (ou un autre numéro).

### Étape 6 : vérifier

Attends une minute (cloud-init travaille), puis depuis ton poste :

```bash
ssh admin@192.168.56.100
cloud-init status       # dans la VM
ping -c1 1.1.1.1        # dans la VM
```

**Tu dois voir :** une connexion sans mot de passe, `status: done`, et un ping qui répond.

Puis sur ton poste : `terraform plan` → **`No changes.`**

### Étape 7 : observer les mises à jour

1. Passe à 2 vCPU, puis `terraform plan`. Est-ce `~` (sur place) ou `-/+` (remplacement) ?
   Applique, puis vérifie dans la VM avec `nproc`.
2. Change le DNS en `9.9.9.9`, puis `terraform plan` et `apply`. Ensuite
   `ssh admin@192.168.56.100` : que se passe-t-il ? Relie ça à l'instance-id du chapitre 4.
3. Sur Proxmox : `qm cloudinit dump <vmid> user`. Retrouve chaque valeur de ton bloc `initialization`.

### Étape 8 : détruire et recréer

```bash
terraform destroy -target=proxmox_virtual_environment_vm.test
terraform apply
ssh admin@192.168.56.100
```

**Tu dois voir :** `REMOTE HOST IDENTIFICATION HAS CHANGED`. Normal : c'est une nouvelle
VM, avec de nouvelles clés. `ssh-keygen -R 192.168.56.100` et c'est reparti.

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- Relis le tableau de traduction de la section 1 : il contient tous les noms de blocs.
- La page de doc de `proxmox_virtual_environment_vm` est très longue : utilise `Ctrl+F`
  pour chercher `initialization`, puis `user_account`.
- Pour construire l'adresse avec masque : `split("/", var.lab_network.cidr)` renvoie une
  liste de 2 éléments. Lequel veux-tu ?
</details>

<details><summary>🟡 Indice 2 : les éléments exacts</summary>

- Disque : `datastore_id = "local-lvm"`, `interface = "scsi0"`,
  `import_from = proxmox_download_file.debian.id`, `size = 10`.
- `keys` est une **liste** : `[trimspace(file("~/.ssh/id_ed25519.pub"))]`, avec les crochets.
- `servers` est aussi une liste : `["1.1.1.1"]`.
- Adresse : `"${local.vm_ips[0]}/${split("/", var.lab_network.cidr)[1]}"`.
  Lis-la de l'intérieur vers l'extérieur dans la console avant de l'utiliser.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```hcl
resource "proxmox_virtual_environment_vm" "test" {
  name      = "vm-test-01"
  node_name = var.___

  cpu {
    cores = ___
  }

  memory {
    dedicated = ___          # en Mo
  }

  operating_system {
    type = "___"
  }

  agent {
    enabled = ___
  }

  serial_device {}

  disk {
    datastore_id = "___"
    interface    = "___"
    import_from  = ___.___.id
    size         = ___       # en Go
  }

  network_device {
    bridge = "___"
  }

  initialization {
    datastore_id = "___"
    upgrade      = ___

    ip_config {
      ipv4 {
        address = "___"
        gateway = ___
      }
    }

    dns {
      servers = [___]
    }

    user_account {
      username = "___"
      keys     = [___]
    }
  }
}

output "vm_test_ip" {
  value = ___
}
```
</details>

## Erreurs fréquentes

| Message ou symptôme | Cause | Solution |
|---------------------|-------|----------|
| `apply` bloqué sur `Still creating...` pendant des minutes | `agent { enabled = true }` sans agent dans la VM | `enabled = false` (chapitre 6 pour l'activer correctement) |
| `Blocks of type "xxx" are not expected here` | bloc au mauvais niveau (par exemple `ipv4` hors de `ip_config`) | vérifie l'arbre de la section 2 |
| `Inappropriate value for attribute "keys": list of string required` | crochets oubliés | `keys = [ ... ]` |
| `disk size ... smaller than` ou erreur de redimensionnement | `size` inférieur à la taille de l'image (3 Go) | `size` ≥ 3 |
| `ssh: connect ... No route to host` | mauvaise IP ou masque, ou la VM boote encore | console : `qm terminal <vmid>` ; `qm cloudinit dump <vmid> network` |
| `Permission denied (publickey)` | mauvaise clé, ou utilisateur différent | `qm cloudinit dump <vmid> user` |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | VM recréée ou instance-id changé | `ssh-keygen -R <ip>` |
| `VM <id> already exists` | `vm_id` déjà utilisé | change `vm_id` ou retire-le (numéro auto) |

## Questions de contrôle

1. Pourquoi Terraform sait-il qu'il faut télécharger l'image avant de créer la VM ?
2. Que se passe-t-il si tu actives l'agent sans l'installer ?
3. Où vont réellement les paramètres du bloc `initialization` ?
4. Pourquoi changer le DNS a-t-il eu un effet sur les clés SSH de la VM ?
5. Pourquoi l'attribut `ipv4_addresses` de la VM est-il vide ?

<details><summary>Réponses</summary>

1. Parce que `import_from` fait référence à `proxmox_download_file.debian.id` : cette
   référence crée une dépendance dans le graphe.
2. Le provider attend l'agent (15 min par défaut) et l'`apply` finit en erreur.
3. Dans le CD-ROM cloud-init (`ide2`) généré par Proxmox : `user-data`, `network-config`
   et `meta-data`. Vérifiable avec `qm cloudinit dump`.
4. Changer la config cloud-init change l'instance-id. Au reboot, cloud-init se croit sur
   une nouvelle machine et régénère les clés SSH de la VM.
5. Cet attribut est rempli grâce à l'agent QEMU, qui est désactivé.
</details>
