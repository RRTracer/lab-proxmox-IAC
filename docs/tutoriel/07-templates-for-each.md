# 7. Templates et plusieurs VM

## Ce que tu vas apprendre

- Créer un **template** Proxmox avec Terraform, et **cloner** des VM à partir de lui.
- Créer N VM à partir d'une seule description, avec `for_each`.
- Pourquoi `count` est dangereux pour une liste de serveurs.
- Renommer sans rien détruire, avec `moved`.

Prérequis : chapitre 6 (modèle de user-data fonctionnel).

## Comprendre

### 1. Pourquoi un template ?

Au chapitre 5, chaque VM importait l'image (copie de 3 Go). Avec un template :

```text
image qcow2  ──import (1 fois)──►  TEMPLATE (vmid 9000, jamais démarré)
                                         │ clone
                     ┌───────────────────┼───────────────────┐
                     ▼                   ▼                   ▼
                  VM web              VM db           VM monitoring
              (+ son user-data)   (+ son user-data)  (+ son user-data)
```

Le template contient le **matériel commun** : disque système, lecteur cloud-init, console
série, agent activé. Chaque clone reçoit **sa** personnalisation (IP, user-data, CPU, RAM).

Pour faire un template avec `proxmox_virtual_environment_vm`, deux arguments :
`template = true` et `started = false` (un template ne démarre jamais).

### 2. Clone complet ou lié

| | Clone complet (`full = true`) | Clone lié (`full = false`) |
|---|---|---|
| Disque | copie indépendante | partage le disque du template (copie à l'écriture) |
| Vitesse | plus lent | quasi instantané |
| Dépendance | aucune | le template ne peut plus être supprimé |
| En prod | ✅ recommandé | à éviter |

### 3. Ce que le clone doit redéfinir

Avec ce provider, la VM clonée est décrite par **ton code** : redéfinis dans le clone
tout ce qui t'importe (cpu, memory, agent, network_device, initialization). Pour le
disque, un bloc `disk` avec la même `interface` (`scsi0`) et une `size` ≥ celle du template
permet d'**agrandir** le disque du clone. Pas de `import_from` dans le clone : le disque
vient du template.

### 4. Créer plusieurs ressources : `count` ou `for_each`

`count` crée N copies **numérotées** :

```hcl
resource "x" "y" {
  count = 3                       # y[0], y[1], y[2]
  name  = "srv-${count.index}"
}
```

`for_each` crée une copie **par clé** d'une map (ou d'un set) :

```hcl
resource "x" "y" {
  for_each = { web = 2, db = 4 }  # y["web"], y["db"]
  name     = each.key             # "web", puis "db"
  cpu      = each.value           # 2, puis 4
}
```

**Le piège de `count`** : avec une liste `["web", "db", "mon"]`, `db` est l'index 1. Si
tu retires `web`, `db` devient l'index 0 et `mon` l'index 1. Terraform voit que `y[0]` a
changé de nom, que `y[1]` aussi, et que `y[2]` a disparu : il **recrée** db et mon et
supprime la 3e. Avec `for_each`, `y["db"]` reste `y["db"]` : seule la VM retirée est touchée.

> **Règle :** `for_each` sur une map pour tout ce qui a une identité (serveurs, réseaux).
> `count` seulement pour « 0 ou 1 » : `count = var.activer_monitoring ? 1 : 0`.

### 5. Référencer une ressource créée avec `for_each`

```hcl
proxmox_virtual_environment_file.user_data["web"].id     # un élément précis
proxmox_virtual_environment_file.user_data[each.key].id  # « celui qui correspond à moi »
```

La seconde forme permet de lier chaque VM à **son** snippet, quand les deux ressources ont
le même `for_each`.

Pour construire un output à partir de toutes les VM, on utilise une expression `for` sur une map :

```hcl
{ for nom, vm in proxmox_virtual_environment_vm.server : nom => vm.vm_id }
# { "web" = 100, "db" = 101 }
```

### 6. Une variable map d'objets avec des valeurs par défaut

```hcl
variable "machines" {
  type = map(object({
    cpu      = optional(number, 1)       # 1 si non précisé
    ram      = optional(number, 1024)
    ip_index = number                    # obligatoire
  }))
}
```

```hcl
# terraform.tfvars
machines = {
  web = { ip_index = 101 }
  db  = { ip_index = 102, cpu = 2, ram = 2048 }
}
```

### 7. `moved` : renommer sans détruire

Si tu renommes `resource "proxmox_virtual_environment_vm" "vm"` en `"server"`, Terraform
voit une ressource supprimée et une nouvelle : il **détruit et recrée** toutes les VM. Le bloc
`moved` lui dit « c'est la même, elle a juste changé d'adresse » :

```hcl
moved {
  from = proxmox_virtual_environment_vm.vm
  to   = proxmox_virtual_environment_vm.server
}
```

Le plan affiche alors `has moved to` et `0 to destroy`. C'est indispensable en prod.

## Pas à pas

> Avant de commencer : détruis ta `vm-test-01` du chapitre 6 (`terraform destroy -target=...`
> pour la VM et son snippet), ou commente-la. On repart sur une base propre.

### Étape 1 : le template

Crée une ressource `proxmox_virtual_environment_vm` nommée `debian13_template` :
- `name = "debian13-cloud"`, `vm_id = 9000` (convention : les templates en 9000+) ;
- `template = true`, `started = false` ;
- 1 vCPU, 1 Go, `operating_system`, `serial_device`, `agent { enabled = true }` ;
- disque `scsi0` importé depuis l'image, `size = 4` ;
- carte réseau sur `vmbr0` ;
- `initialization { datastore_id = "local-lvm" }` (juste le lecteur cloud-init).

`terraform apply`.

**Tu dois voir :** dans l'interface web, `9000 (debian13-cloud)` avec une icône de template
(et non d'écran). Il ne démarre pas.

### Étape 2 : la variable `vms`

Dans `variables.tf`, une variable `vms` de type `map(object(...))` avec :
`cpu` (optionnel, 1), `ram` (optionnel, 1024), `disk` (optionnel, 8), `ip_index` (obligatoire),
`packages` (optionnel, liste vide).

Dans `terraform.tfvars` : trois VM, `web` (.101), `db` (.102, 2 vCPU, 2 Go),
`monitoring` (.103). Ajoute `htop` à l'une d'elles.

Vérifie dans la console : `var.vms["db"].cpu` → `2`, `var.vms["web"].cpu` → `1`.

### Étape 3 : les snippets

Une ressource `proxmox_virtual_environment_file` nommée `user_data`, avec
`for_each = var.vms`. Le nom du fichier et le hostname dépendent de `each.key`. Pense
à **toujours** ajouter `qemu-guest-agent` aux paquets, en plus de `each.value.packages`
(la fonction `concat()` assemble deux listes).

`terraform plan` : **tu dois voir** 3 fichiers à créer, `user_data["db"]`,
`user_data["monitoring"]` et `user_data["web"]`.

### Étape 4 : les VM clonées

Une ressource `proxmox_virtual_environment_vm` nommée `vm`, avec `for_each = var.vms` :
- `name` = `each.key` ;
- bloc `clone` vers le template (son `vm_id`, par référence), clone complet ;
- cpu, memory, disque (`scsi0`, taille depuis `each.value.disk`), réseau, agent ;
- `initialization` : IP calculée avec `cidrhost` et `each.value.ip_index`, DNS, et le
  snippet correspondant (`[each.key]`).

Un output `vm_ips` : une map nom → IP (depuis `ipv4_addresses`).

`terraform apply`. **Tu dois voir :** 3 VM créées (1 à 2 minutes chacune, en parallèle),
puis :

```text
vm_ips = {
  "db" = "192.168.56.102"
  "monitoring" = "192.168.56.103"
  "web" = "192.168.56.101"
}
```

Vérifie : `ssh admin@192.168.56.102 nproc` → `2`.

### Étape 5 : supprimer une VM du milieu

Retire `db` de `terraform.tfvars`, puis `terraform plan`.

**Tu dois voir :** `Plan: 0 to add, 0 to change, 2 to destroy.` : la VM `db` et son
snippet. `web` et `monitoring` ne sont **pas** touchées. Applique.

*(Si tu veux voir le désastre `count`, demande-moi : on peut faire l'expérience sur un
exemple jetable.)*

### Étape 6 : renommer avec `moved`

Renomme la ressource `vm` en `server` (et mets à jour l'output). Lance `terraform plan`
**sans** `moved` : lis le plan (combien de destructions ?), mais **n'applique pas**.
Ajoute ensuite le bloc `moved` et relance.

**Tu dois voir :** `has moved to` pour chaque VM, et `Plan: 0 to add, 0 to change, 0 to destroy.`
Applique (ça ne touche que le state). Tu peux ensuite garder le bloc `moved` (conseillé
tant que d'autres personnes ou d'autres states pourraient avoir l'ancienne adresse).

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- Le template, c'est ta VM du chapitre 5 sans IP ni utilisateur, avec `template` et `started`.
- Dans la ressource avec `for_each`, `each.key` est le nom (`"web"`) et `each.value` l'objet (`{ cpu = 1, ... }`).
- Output : une expression `for` sur la map des VM (section 5 de « Comprendre »).
</details>

<details><summary>🟡 Indice 2 : les éléments exacts</summary>

- Clone : `clone { vm_id = proxmox_virtual_environment_vm.debian13_template.vm_id  full = true }` (sur deux lignes).
- Paquets : `concat(["qemu-guest-agent"], each.value.packages)`.
- IP : `"${cidrhost(var.lab_network.cidr, each.value.ip_index)}/24"`.
- Snippet de la VM : `proxmox_virtual_environment_file.user_data[each.key].id`.
- Output : `{ for nom, vm in proxmox_virtual_environment_vm.vm : nom => vm.ipv4_addresses[1][0] }`.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```hcl
variable "vms" {
  description = "VM à créer, indexées par nom"
  type = map(object({
    cpu      = optional(number, ___)
    ram      = optional(number, ___)
    disk     = optional(number, ___)
    ip_index = ___
    packages = optional(list(string), [])
  }))
}
```

```hcl
resource "proxmox_virtual_environment_file" "user_data" {
  for_each     = ___
  content_type = "snippets"
  datastore_id = "local"
  node_name    = var.node_name

  source_raw {
    file_name = "${___}-user-data.yaml"
    data = templatefile("${path.module}/templates/user-data.yaml.tftpl", {
      hostname = ___
      username = "admin"
      ssh_key  = trimspace(file("~/.ssh/id_ed25519.pub"))
      packages = concat([___], ___)
    })
  }
}

resource "proxmox_virtual_environment_vm" "vm" {
  for_each  = ___
  name      = ___
  node_name = var.node_name

  clone {
    vm_id = ___
    full  = ___
  }

  cpu    { cores = each.value.___ }
  memory { dedicated = each.value.___ }
  agent  { enabled = true }

  disk {
    datastore_id = "local-lvm"
    interface    = "scsi0"
    size         = ___
  }

  network_device { bridge = "vmbr0" }

  initialization {
    datastore_id = "local-lvm"
    ip_config {
      ipv4 {
        address = "${cidrhost(___, ___)}/24"
        gateway = ___
      }
    }
    dns { servers = ["1.1.1.1"] }
    user_data_file_id = proxmox_virtual_environment_file.user_data[___].id
  }
}

output "vm_ips" {
  value = { for nom, vm in ___ : nom => ___ }
}
```
</details>

## Erreurs fréquentes

| Message ou symptôme | Cause | Solution |
|---------------------|-------|----------|
| `The "for_each" value depends on resource attributes that cannot be determined until apply` | la map du `for_each` dépend d'une valeur `(known after apply)` | le `for_each` doit reposer sur des valeurs connues d'avance (variables, locals fixes) |
| `Invalid index` sur `ipv4_addresses[1][0]` | l'agent n'a pas encore répondu, ou il n'est pas activé | vérifie `agent { enabled = true }` et l'agent dans le user-data |
| le template démarre | `started = false` oublié | ajoute-le ; un template ne doit jamais tourner |
| `disk resize failed` / taille refusée sur le clone | `size` du clone inférieur à celle du template | `size` du clone ≥ `size` du template |
| Les 3 VM ont la même IP | `each.value.ip_index` oublié dans `cidrhost` | vérifie l'IP dans le plan avant d'appliquer |
| `Error: VM 9000 already exists` | un template 9000 existe déjà (essai précédent) | supprime-le dans l'interface, ou importe-le, ou change de vmid |

## Questions de contrôle

1. Pourquoi `count` est-il dangereux pour une liste de serveurs ?
2. Qu'est-ce qui distingue un clone lié d'un clone complet, et lequel choisir en prod ?
3. À quoi sert `moved`, et que se passe-t-il sans lui ?
4. Pourquoi le snippet et la VM ont-ils le même `for_each` ?

<details><summary>Réponses</summary>

1. Les éléments sont identifiés par leur position : retirer un élément du milieu décale
   tous les suivants, que Terraform modifie ou recrée.
2. Le clone complet a son propre disque ; le clone lié partage celui du template (rapide,
   mais le template devient indispensable). En prod : clone complet.
3. Il indique à Terraform qu'une ressource a changé d'adresse dans le code. Sans lui,
   Terraform détruit l'ancienne et en crée une nouvelle.
4. Pour avoir exactement un snippet par VM, avec les mêmes clés : `user_data[each.key]`
   relie chaque VM à son propre fichier.
</details>
