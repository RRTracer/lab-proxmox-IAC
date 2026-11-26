# 1. Les bases de Terraform

## Ce que tu vas apprendre

- Lire et écrire la syntaxe HCL.
- Ce que font `init`, `plan`, `apply`, `destroy`, et dans quel ordre.
- Te connecter à Proxmox **sans écrire de secret dans le code**.
- Lire des informations avec une data source et les afficher avec un output.

## Comprendre

### 1. Déclaratif : tu décris le résultat, pas les étapes

Un script bash dit : « crée la VM, puis ajoute un disque, puis démarre-la ».
Terraform dit : « je veux une VM avec un disque, démarrée ». C'est Terraform qui
calcule les étapes pour y arriver, en comparant trois choses :

```text
  ton code (.tf)   →  ce que tu VEUX
  le state         →  ce que Terraform CROIT avoir créé
  l'API Proxmox    →  ce qui EXISTE vraiment
```

- Si tu lances deux fois de suite le même `apply`, la deuxième fois il ne fait **rien** :
  la réalité correspond déjà au code. On dit que c'est **idempotent**.
- Si tu supprimes un bloc du code, Terraform **supprime** l'objet correspondant.

### 2. La syntaxe HCL en 5 minutes

Un fichier `.tf` est une suite de **blocs**. Un bloc a un type, 0 à 2 étiquettes, et un
contenu entre accolades :

```hcl
# commentaire
type_de_bloc "etiquette1" "etiquette2" {
  argument = valeur          # un argument : nom = valeur

  sous_bloc {                # un bloc imbriqué : pas de "="
    autre_argument = 42
  }
}
```

Les types de valeurs :

```hcl
texte    = "bonjour"                     # string, toujours entre guillemets doubles
nombre   = 2048                          # number, sans guillemets
booleen  = true                          # bool : true / false
liste    = ["a", "b", "c"]               # list
objet    = { nom = "web", cpu = 2 }      # map / object
calcul   = "vm-${var.nom}"               # interpolation : ${...} dans une chaîne
ref      = data.type.nom.attribut        # référence à une autre valeur, SANS guillemets
```

> ⚠️ Dans ton essai `null_resource`, tu avais écrit `count = "${length(var.hosts)}"`.
> C'est la syntaxe de Terraform 0.11 (2018), encore très présente dans les vieux tutos.
> Aujourd'hui on écrit directement `count = length(var.hosts)`. On n'utilise `"${...}"`
> que pour **construire une chaîne** : `"vm-${var.nom}"`.

Les noms de fichiers n'ont **aucune importance** pour Terraform : il lit tous les `.tf`
du dossier comme un seul gros fichier. Le découpage (`versions.tf`, `main.tf`...) sert
seulement aux humains. La convention :

| Fichier | Contenu |
|---------|---------|
| `versions.tf` | bloc `terraform { ... }` : versions de Terraform et des providers |
| `providers.tf` | blocs `provider` |
| `main.tf` | les ressources et data sources |
| `variables.tf` | les `variable` (chapitre 2) |
| `outputs.tf` | les `output` |

### 3. Les briques

| Brique | Rôle | Exemple d'adresse |
|--------|------|-------------------|
| `terraform { required_providers {...} }` | quels plugins télécharger, et en quelle version | |
| `provider "proxmox" {...}` | comment se connecter (URL, authentification) | |
| `resource "type" "nom"` | un objet que Terraform **crée et gère** | `proxmox_download_file.debian` |
| `data "type" "nom"` | un objet que Terraform **lit** sans le gérer | `data.proxmox_version.pve` |
| `output "nom"` | une valeur affichée à la fin | `terraform output nom` |

Le **type** vient du provider (tu ne l'inventes pas, il est dans la doc). Le **nom** est
choisi par toi : c'est un identifiant local, il n'est jamais envoyé à Proxmox.

### 4. Le cycle de travail

```text
terraform init       1 fois au début (et à chaque nouveau provider/module)
     │                  télécharge les providers dans .terraform/, crée .terraform.lock.hcl
     ▼
terraform fmt        remet le code en forme (indentation, alignement des =)
terraform validate   vérifie la syntaxe et les noms d'arguments, SANS contacter l'API
     │
     ▼
terraform plan       contacte l'API, compare, AFFICHE ce qui changerait. Ne modifie rien.
     │
     ▼
terraform apply      refait un plan, demande "yes", puis APPLIQUE
terraform destroy    supprime tout ce que Terraform gère dans ce dossier
```

### 5. Les contraintes de version

```hcl
version = "0.122.0"    # exactement cette version
version = "~> 0.122"   # 0.122 ou plus, mais en restant en 0.x
version = ">= 0.100"   # n'importe quelle version à partir de 0.100 (risqué)
```

Le fichier `.terraform.lock.hcl`, créé par `init`, enregistre la version **réellement**
téléchargée. Tant qu'il existe, `init` reprend la même. Pour monter de version
volontairement : `terraform init -upgrade`.

### 6. L'authentification sans secret dans le code

Le provider bpg cherche ses paramètres à deux endroits : dans le bloc `provider`, **ou**
dans des variables d'environnement. Ton `.proxmox.env` définit justement :

| Variable d'environnement | Équivalent dans le bloc provider |
|--------------------------|----------------------------------|
| `PROXMOX_VE_ENDPOINT` | `endpoint` |
| `PROXMOX_VE_API_TOKEN` | `api_token` |
| `PROXMOX_VE_INSECURE` | `insecure` |
| `PROXMOX_VE_SSH_USERNAME` / `_PASSWORD` | bloc `ssh { username, password }` |

Si l'environnement est chargé, ton bloc provider peut donc être **vide** : `provider "proxmox" {}`.
C'est la bonne pratique : le même code marchera en prod avec d'autres variables.

## Pas à pas

On crée un projet qui **ne crée rien** : il lit des informations sur ton Proxmox.
Toutes les commandes se lancent dans `terraform/`, après `source ../.proxmox.env`.

### Étape 1 : déclarer le provider (`versions.tf`)

Écris un bloc `terraform` qui :
- exige Terraform 1.5 ou plus (`required_version`) ;
- déclare le provider nommé `proxmox`, de source `bpg/proxmox`, en version `0.122.0`.

Puis lance `terraform init`.

**Tu dois voir :** `Installing bpg/proxmox v0.122.0...` puis
`Terraform has been successfully initialized!`. Un dossier `.terraform/` et un fichier
`.terraform.lock.hcl` sont apparus.

### Étape 2 : configurer le provider (`providers.tf`)

Un bloc provider vide. Lance `terraform validate`.

**Tu dois voir :** `Success! The configuration is valid.`

### Étape 3 : lire la version de Proxmox (`main.tf`)

Ajoute une data source de type `proxmox_version`. Elle n'a besoin d'aucun argument :
le bloc est vide. Choisis-lui un nom, par exemple `pve`.

### Étape 4 : lire la liste des nœuds

Ajoute une data source de type `proxmox_virtual_environment_nodes`. Elle non plus n'a
besoin d'aucun argument.

### Étape 5 : afficher les résultats (`outputs.tf`)

Deux outputs :
- `pve_version` : l'attribut `version` de la première data source ;
- `node_names` : l'attribut `names` de la seconde.

Lance `terraform plan`.

**Tu dois voir :**

```text
Changes to Outputs:
  + node_names  = [
      + "pve",
    ]
  + pve_version = "9.2.41"
```

Aucune ressource à créer (`No changes` côté infrastructure) : normal, on ne fait que lire.

### Étape 6 : appliquer et relire

```bash
terraform apply          # tape "yes"
terraform output
terraform output -json node_names
```

**Tu dois voir :** les deux valeurs. Elles sont maintenant enregistrées dans le state.

### Étape 7 : vérifier qu'aucun secret n'est dans le code

```bash
grep -ri -E "token|password|secret" *.tf
```

**Tu dois voir :** rien du tout.

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- Étape 1 : dans la doc du provider, page d'accueil, il y a un exemple complet de bloc
  `terraform { required_providers { ... } }`.
- Étapes 3 et 4 : dans la doc, colonne de gauche, rubrique **Data Sources**. Pour savoir
  quels attributs tu peux lire, regarde la section **Attribute Reference** de chaque page.
- Étape 5 : un output a un seul argument obligatoire, `value`.
</details>

<details><summary>🟡 Indice 2 : les noms exacts</summary>

- Dans `required_providers`, chaque provider est un **objet** avec deux clés : `source` et `version`.
- La référence à une data source suit le modèle `data.<TYPE>.<NOM>.<ATTRIBUT>`.
  Exemple neutre : `data.aws_region.actuelle.name`.
- Les attributs dont tu as besoin s'appellent `version` (data `proxmox_version`) et
  `names` (data `proxmox_virtual_environment_nodes`).
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```hcl
# versions.tf
terraform {
  required_version = "___"
  required_providers {
    proxmox = {
      source  = "___"
      version = "___"
    }
  }
}
```

```hcl
# providers.tf
provider "___" {}
```

```hcl
# main.tf
data "proxmox_version" "___" {}
data "___" "all" {}
```

```hcl
# outputs.tf
output "pve_version" {
  value = data.___.___.___
}
output "node_names" {
  value = ___
}
```
</details>

## Pour aller plus loin

- `TF_LOG=DEBUG terraform plan 2>&1 | less` : cherche `/api2/json/version`. Tu vois
  l'appel HTTP exact que fait le provider. Très utile pour déboguer plus tard.
- Change la version en `"~> 0.122"` et relance `init` : que dit Terraform ? Puis `init -upgrade`.
- Tape `terraform console` puis `data.proxmox_virtual_environment_nodes.all` : tu vois
  **tous** les attributs disponibles. Quitte avec `exit`.

## Erreurs fréquentes

| Message | Cause | Solution |
|---------|-------|----------|
| `Missing Proxmox VE API Endpoint` | les variables d'environnement ne sont pas chargées | `source ../.proxmox.env` dans **ce** terminal |
| `Failed to query available provider packages` / `hashicorp/proxmox` | le bloc `required_providers` manque ou a une faute : Terraform cherche un provider `hashicorp/proxmox` qui n'existe pas | vérifie `source = "bpg/proxmox"` et relance `init` |
| `Inconsistent dependency lock file` | tu as changé la version après un `init` | `terraform init -upgrade` |
| `Reference to undeclared resource` | il manque `data.` devant le type, ou faute dans le nom | une data source commence **toujours** par `data.` |
| `Unsupported attribute` | l'attribut n'existe pas pour cette data source | regarde **Attribute Reference** dans la doc |
| `x509: certificate signed by unknown authority` | le certificat auto-signé est refusé | vérifie `PROXMOX_VE_INSECURE=true` dans l'environnement |

## Questions de contrôle

1. Quelle différence entre `resource` et `data` ? Que fait `destroy` sur une `data` ?
2. Pourquoi `validate` réussit-il même si la VM Proxmox est éteinte, alors que `plan` échoue ?
3. Un collègue a la 0.120 en local et toi la 0.122. Qui gagne, et grâce à quel fichier ?
4. Que se passe-t-il si tu renommes `main.tf` en `toto.tf` ?

<details><summary>Réponses</summary>

1. Une `resource` est créée, modifiée et supprimée par Terraform. Une `data` est
   seulement lue : `destroy` ne la touche pas (il n'y a rien à supprimer).
2. `validate` ne fait que vérifier le code (syntaxe, noms d'arguments) avec le schéma
   du provider. `plan` doit interroger l'API pour connaître la réalité.
3. Celui qui est inscrit dans le `.terraform.lock.hcl` commité. C'est pour ça qu'il se commite.
4. Rien : Terraform lit tous les `.tf` du dossier, quel que soit leur nom.
</details>
