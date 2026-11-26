# 9. Les modules

## Ce que tu vas apprendre

- Ce qu'est un module, et pourquoi tout code Terraform en est déjà un.
- Concevoir une bonne **interface** de module (entrées, sorties).
- Appeler un module avec `for_each`.
- Déplacer du code existant dans un module **sans rien recréer**.

Prérequis : chapitre 7 (VM avec `for_each`).

## Comprendre

### 1. Un module, c'est un dossier

Ton dossier `terraform/` est déjà un module : le **module racine**. Un module enfant est
un autre dossier, appelé depuis le module racine :

```text
terraform/
├── main.tf                ← module racine : appelle le module
├── variables.tf
├── outputs.tf
└── modules/
    └── vm/                ← module enfant
        ├── versions.tf    ← required_providers (obligatoire ici, voir plus bas)
        ├── variables.tf   ← ses ENTRÉES
        ├── main.tf        ← ses ressources (snippet + VM)
        ├── outputs.tf     ← ses SORTIES
        └── templates/user-data.yaml.tftpl
```

L'analogie : un module est une **fonction**. Les variables sont ses paramètres, les
outputs ses valeurs de retour. Le module racine l'appelle :

```hcl
module "web" {
  source = "./modules/vm"      # où se trouve le module
  name   = "web"               # chaque argument = une variable du module
  cores  = 2
}

# utiliser une sortie :
#   module.web.ipv4
```

À l'intérieur du module, `var.name` vaut `"web"`. Le module ne voit **rien d'autre** que
ses variables : pas les variables du module racine, pas ses ressources. Tout ce dont il a
besoin doit lui être **passé**.

### 2. Ce qui doit être dans le module, et ce qui n'y est pas

| Dans le module | Hors du module (racine) |
|----------------|-------------------------|
| les ressources d'**une** VM : snippet + VM | le bloc `provider` |
| `required_providers` (source du provider) | le téléchargement de l'image, le template |
| des valeurs par défaut sensées | la liste des VM (`tfvars`) |
| des validations sur les entrées | les réseaux |

**Pourquoi pas de bloc `provider` dans un module ?** Parce que c'est l'appelant qui décide
où et comment se connecter (lab ou prod). Le module hérite du provider de la racine.

**Mais `required_providers` est obligatoire dans le module.** Sans lui, Terraform suppose
que le provider `proxmox` est `hashicorp/proxmox` (qui n'existe pas), et `init` échoue.
Dans le module, ce bloc indique seulement la **source** (`bpg/proxmox`), pas forcément la
version exacte (c'est la racine qui la fixe).

### 3. Une bonne interface

- **Peu d'entrées obligatoires** : nom, IP. Le reste a des défauts (1 CPU, 1 Go...).
- **Des types précis** et des **validations** : le module refuse une RAM de 12 Mo.
- **Les sorties utiles à l'appelant** : `vm_id`, `name`, `ipv4`.
- **Pas d'effet caché** : le module ne crée que ce que son nom annonce.

### 4. Appeler un module avec `for_each`

```hcl
module "vm" {
  source   = "./modules/vm"
  for_each = var.vms

  name  = each.key
  cores = each.value.cpu
  # ...
}

# sorties : module.vm["web"].ipv4
# toutes :  { for k, m in module.vm : k => m.ipv4 }
```

### 5. Déplacer du code existant dans un module

Ta VM `web` a pour adresse `proxmox_virtual_environment_vm.server["web"]`. Dans le
module, elle deviendra `module.vm["web"].proxmox_virtual_environment_vm.this`. Pour
Terraform, c'est une autre adresse : sans précaution, il **détruit et recrée** toutes tes VM.

La solution : un bloc `moved` **par VM** (un bloc `moved` ne peut pas utiliser `for_each`) :

```hcl
moved {
  from = proxmox_virtual_environment_vm.server["web"]
  to   = module.vm["web"].proxmox_virtual_environment_vm.this
}
moved {
  from = proxmox_virtual_environment_file.user_data["web"]
  to   = module.vm["web"].proxmox_virtual_environment_file.user_data
}
# ... et pareil pour chaque VM
```

Convention : à l'intérieur d'un module qui gère **une** chose, on nomme la ressource
principale `this`.

## Pas à pas

### Étape 1 : la structure

Crée `terraform/modules/vm/` avec les fichiers de la section 1. Déplace
`templates/user-data.yaml.tftpl` dans `modules/vm/templates/` (dans le module, on y
accédera avec `${path.module}/templates/...`).

### Étape 2 : `versions.tf` du module

Un bloc `terraform` avec seulement `required_providers` : `proxmox` de source `bpg/proxmox`.

### Étape 3 : les entrées (`modules/vm/variables.tf`)

Liste tout ce que tes ressources VM et snippet utilisent aujourd'hui et qui ne vient pas
d'elles-mêmes. Il te faut au minimum :

| Variable | Type | Défaut |
|----------|------|--------|
| `name` | string | obligatoire |
| `node_name` | string | `"pve"` |
| `template_vm_id` | number | obligatoire |
| `cores` | number | 1 |
| `memory` | number | 1024 |
| `disk_size` | number | 8 |
| `bridge` | string | obligatoire |
| `ipv4_address` | string (avec masque) | obligatoire |
| `ipv4_gateway` | string | `null` (pas de passerelle) |
| `dns_servers` | list(string) | `["1.1.1.1"]` |
| `username` | string | `"admin"` |
| `ssh_public_key` | string | obligatoire |
| `packages` | list(string) | `[]` |

Ajoute au moins deux validations : `memory >= 512`, et une `ipv4_address` qui contient un `/`.

### Étape 4 : les ressources (`modules/vm/main.tf`)

Copie ta ressource snippet et ta ressource VM du chapitre 7 dans le module, puis :
- renomme-les : `user_data` (snippet) et `this` (VM) ;
- retire les `for_each` : le module gère **une** VM ;
- remplace chaque `each.key` et `each.value.xxx` par `var.xxx` ;
- la VM référence le snippet du module : `proxmox_virtual_environment_file.user_data.id`.

### Étape 5 : les sorties (`modules/vm/outputs.tf`)

`vm_id`, `name`, `ipv4` (l'IP remontée par l'agent).

### Étape 6 : appeler le module depuis la racine

Dans le `main.tf` de la racine, **remplace** tes deux ressources (snippet + VM) par un
bloc `module "vm"` avec `for_each = var.vms`, qui passe les bonnes valeurs.

Ajoute les blocs `moved` (2 par VM). Puis :

```bash
terraform init          # obligatoire : nouveau module
terraform plan
```

**Tu dois voir :** des lignes `has moved to module.vm[...]` et
`Plan: 0 to add, 0 to change, 0 to destroy.` (ou seulement des `~` mineurs si tu as
légèrement changé quelque chose : lis-les !). **Si tu vois un `destroy`, n'applique pas** :
il manque un `moved` ou une valeur diffère.

### Étape 7 : documenter

`modules/vm/README.md` : à quoi sert le module, tableau des entrées et des sorties, un
exemple d'appel. C'est ce que tu liras dans 6 mois.

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- Pour trouver les entrées du module : dans ton code VM, surligne toutes les expressions
  `each.xxx`, `var.xxx` et `local.xxx` : chacune devient (ou alimente) une variable du module.
- L'IP avec masque se calcule à la racine (où tu connais le réseau), et se passe toute faite au module.
</details>

<details><summary>🟡 Indice 2 : les éléments exacts</summary>

- `versions.tf` du module :
  `terraform { required_providers { proxmox = { source = "bpg/proxmox" } } }` (sur plusieurs lignes).
- Validation de l'IP : `condition = can(regex("/", var.ipv4_address))` ou `strcontains(var.ipv4_address, "/")`.
- `ipv4_gateway` à `null` : dans le bloc `ipv4`, `gateway = var.ipv4_gateway` ; une valeur
  `null` signifie « argument non défini ».
- Sortie IP : `proxmox_virtual_environment_vm.this.ipv4_addresses[1][0]`.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```hcl
# modules/vm/variables.tf (extrait)
variable "name" {
  description = "Nom de la VM (et hostname)"
  type        = string
}

variable "memory" {
  description = "RAM en Mo"
  type        = number
  default     = ___
  validation {
    condition     = ___
    error_message = "___"
  }
}

variable "ipv4_gateway" {
  description = "Passerelle (null = pas de route par défaut sur cette carte)"
  type        = string
  default     = ___
}
```

```hcl
# modules/vm/main.tf (extrait)
resource "proxmox_virtual_environment_file" "user_data" {
  content_type = "snippets"
  datastore_id = "local"
  node_name    = var.___
  source_raw {
    file_name = "${var.___}-user-data.yaml"
    data = templatefile("${path.module}/templates/user-data.yaml.tftpl", {
      hostname = var.___
      username = var.___
      ssh_key  = var.___
      packages = concat(["qemu-guest-agent"], var.___)
    })
  }
}

resource "proxmox_virtual_environment_vm" "this" {
  name      = var.___
  node_name = var.___
  clone {
    vm_id = var.___
    full  = true
  }
  # ... cpu, memory, agent, disk, network_device avec var.xxx ...
  initialization {
    datastore_id = "local-lvm"
    ip_config {
      ipv4 {
        address = var.___
        gateway = var.___
      }
    }
    dns { servers = var.___ }
    user_data_file_id = ___.___.id
  }
}
```

```hcl
# racine : main.tf
module "vm" {
  source   = "./modules/vm"
  for_each = var.vms

  name           = each.key
  template_vm_id = ___
  cores          = each.value.___
  memory         = each.value.___
  bridge         = ___
  ipv4_address   = "${cidrhost(___, each.value.ip_index)}/24"
  ipv4_gateway   = ___
  ssh_public_key = trimspace(file("~/.ssh/id_ed25519.pub"))
  packages       = each.value.___
}

moved {
  from = proxmox_virtual_environment_vm.server["web"]
  to   = module.vm["web"].proxmox_virtual_environment_vm.this
}
# ... un moved par ressource et par VM
```
</details>

## Erreurs fréquentes

| Message | Cause | Solution |
|---------|-------|----------|
| `Module not installed` | nouveau module, `init` pas relancé | `terraform init` |
| `Failed to query available provider packages: hashicorp/proxmox` | `required_providers` absent du module | ajoute `versions.tf` dans le module |
| `Unsupported argument` dans le bloc `module` | tu passes un argument qui n'est pas une variable du module | ajoute la variable au module, ou corrige le nom |
| `Missing required argument` | une variable sans défaut n'est pas passée | passe-la dans le bloc `module` |
| `Reference to undeclared input variable` dans le module | le module utilise `var.x` sans la déclarer | chaque `var.x` doit être déclarée dans le module |
| le plan veut détruire et recréer après la migration | un `moved` manque, ou l'adresse est mal écrite | compare avec `terraform state list` (adresses exactes, guillemets compris) |
| `Invalid template ... no such file` | le modèle n'a pas suivi, ou `path.module` oublié | `${path.module}/templates/...` dans le module |

## Questions de contrôle

1. Pourquoi un module ne doit-il pas contenir de bloc `provider` ?
2. Pourquoi doit-il quand même contenir `required_providers` ?
3. Que se passe-t-il lors d'une migration vers un module sans `moved` ?
4. Comment versionner un module partagé entre plusieurs projets ?

<details><summary>Réponses</summary>

1. C'est l'appelant qui choisit la connexion (lab, prod, autre nœud). Le module hérite du
   provider de la racine ; un module avec son propre `provider` ne peut pas être réutilisé
   proprement (ni utilisé avec `for_each`).
2. Pour que Terraform sache **quel** provider `proxmox` utiliser : sans ça, il cherche
   `hashicorp/proxmox`.
3. Les adresses changent : Terraform détruit toutes les VM et les recrée dans le module.
4. Dans un dépôt Git avec des tags, appelé par
   `source = "git::https://.../modules.git//vm?ref=v1.2.0"` ; ou dans un registry privé. On
   fige la version (`ref`) pour qu'une évolution du module ne casse pas les projets existants.
</details>
