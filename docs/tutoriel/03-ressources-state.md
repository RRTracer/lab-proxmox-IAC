# 3. Ressources et state

## Ce que tu vas apprendre

- Créer ta première vraie ressource : l'image disque Debian sur Proxmox.
- Lire un plan comme un pro, et repérer les remplacements dangereux.
- Comprendre le state : ce qu'il contient, comment l'inspecter.
- Gérer la **dérive** (quelqu'un a modifié l'infra à la main).
- **Importer** un objet existant, et découvrir les limites de l'import.

## Comprendre

### 1. Le state : la mémoire de Terraform

Quand Terraform crée un objet, Proxmox lui renvoie un **ID**. Terraform note dans
`terraform.tfstate` : « ma ressource `proxmox_download_file.debian` correspond à l'objet
`local:import/debian-13-genericcloud-amd64.qcow2` ».

```text
  code (.tf)                       state                          Proxmox
  ───────────                      ─────                          ───────
  resource "proxmox_download_file" "debian"
                          ───►  proxmox_download_file.debian  ───►  local:import/debian-13...qcow2
                                id = "local:import/..."
```

Sans ce lien, Terraform ne saurait pas que ce fichier est « à lui » : il essaierait de
le recréer à chaque `apply`.

Règles d'or :
- le state contient **des secrets en clair** : il ne va jamais dans Git ;
- on ne l'édite **jamais** à la main : on utilise les commandes `terraform state ...` ;
- un seul `apply` à la fois sur un state (sinon corruption ; on verra le verrouillage au chapitre 10).

Commandes d'inspection :

```bash
terraform state list                 # liste des ressources connues
terraform state show <adresse>       # tous les attributs d'une ressource
terraform show                       # tout le state, lisible
```

### 2. L'adresse d'une ressource

`proxmox_download_file.debian` = `<type>.<nom>`. C'est cette adresse que tu utilises
dans les commandes, dans les références (`proxmox_download_file.debian.id`) et dans le plan.

### 3. Lire un plan

```text
  # proxmox_download_file.debian will be created
  + resource "proxmox_download_file" "debian" {
      + content_type = "import"                 ← valeur que TU as écrite
      + id           = (known after apply)      ← valeur connue seulement après création
      ...
    }

Plan: 1 to add, 0 to change, 0 to destroy.    ← le résumé : lis-le TOUJOURS
```

| Symbole | Sens | Danger |
|---------|------|--------|
| `+` | création | aucun |
| `~` | modification sur place | faible |
| `-/+` | **destruction puis recréation** | ⚠️ perte des données de l'objet |
| `-` | suppression | ⚠️ |
| `<=` | lecture d'une data source | aucun |

Quand tu vois `-/+`, cherche le commentaire `# forces replacement` : il indique **quel
argument** oblige à recréer. Sur un fichier image, ce n'est pas grave. Sur une VM avec
une base de données, c'est une catastrophe. Prends ce réflexe dès maintenant.

### 4. Les valeurs « known after apply »

Certaines valeurs n'existent qu'après la création (un ID, une IP...). Terraform les
affiche `(known after apply)`. Tu peux quand même y faire référence ailleurs : Terraform
attendra la création avant de s'en servir. C'est le **graphe de dépendances**.

### 5. La dérive (drift)

Si quelqu'un modifie ou supprime un objet **en dehors** de Terraform (dans l'interface
web, avec `qm`...), le prochain `plan` relit la réalité, constate l'écart, et propose de
revenir à ce que dit le code.

```bash
terraform plan                 # détecte et propose de corriger
terraform plan -refresh-only   # montre seulement la dérive, ne propose rien
```

### 6. L'import : adopter un objet existant

En prod, tu auras des objets créés à la main avant Terraform. L'import permet de les
ajouter au state **sans les recréer**. Méthode moderne : un bloc `import` dans le code.

```hcl
import {
  to = <adresse de la ressource dans ton code>
  id = "<identifiant de l'objet réel, au format attendu par le provider>"
}
```

Le format de l'`id` dépend de chaque ressource : il est indiqué en bas de sa page de
doc, section **Import**. Pour `proxmox_download_file`, c'est `<nœud>/<id du fichier>`,
par exemple `pve/local:iso/mon-fichier.iso`.

**La limite de l'import :** Terraform ne peut récupérer que ce que l'API sait dire.
Proxmox ne mémorise pas **l'URL** depuis laquelle un fichier a été téléchargé. Après un
import, Terraform voit donc une URL dans ton code mais aucune dans la réalité, et croit
qu'il doit **re-télécharger** le fichier (`-/+`). La parade : lui dire d'ignorer cet
argument avec `lifecycle { ignore_changes = [...] }`. Tu rencontreras souvent ce genre
de cas en prod.

### 7. Le bloc lifecycle

Il modifie le comportement de Terraform pour une ressource :

```hcl
lifecycle {
  prevent_destroy       = true          # refuse tout plan qui supprimerait cette ressource
  ignore_changes        = [argument]    # ne pas tenir compte des écarts sur cet argument
  create_before_destroy = true          # en cas de remplacement : créer le nouveau AVANT de supprimer l'ancien
}
```

## Pas à pas

Toujours dans `terraform/`, avec `source ../.proxmox.env`.

### Étape 1 : écrire la ressource

Dans `main.tf`, une ressource `proxmox_download_file` nommée `debian` :

| Argument | Valeur |
|----------|--------|
| `content_type` | `"import"` (type de contenu Proxmox prévu pour les images de disque) |
| `datastore_id` | `"local"` (le stockage qui accepte ce type) |
| `node_name` | ta variable du chapitre 2 |
| `url` | `https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2` |

Ajoute un output `debian_image_id` qui affiche son attribut `id`.

### Étape 2 : lire le plan

```bash
terraform plan
```

**Tu dois voir :** `# proxmox_download_file.debian will be created` et
`Plan: 1 to add, 0 to change, 0 to destroy.` Prends le temps de lire chaque ligne :
quelles valeurs viennent de toi ? Lesquelles sont des valeurs par défaut du provider ?
Lesquelles sont `(known after apply)` ?

### Étape 3 : appliquer

```bash
terraform apply
```

**Tu dois voir :** `Creation complete after ...s [id=local:import/debian-13-genericcloud-amd64.qcow2]`
(l'image pèse environ 330 Mo). Dans l'interface web : `pve` → `local` → **Import** : le fichier est là.

### Étape 4 : explorer le state

```bash
terraform state list
terraform state show proxmox_download_file.debian
terraform plan
```

**Tu dois voir :** une seule ressource, tous ses attributs, puis `No changes.` (la réalité
correspond au code : idempotence).

### Étape 5 : provoquer une dérive

Dans l'interface web, supprime le fichier (sélectionne-le dans Import → **Remove**).
Puis :

```bash
terraform plan -refresh-only
terraform plan
```

**Tu dois voir :** le premier indique que l'objet a disparu. Le second propose de le
**recréer** (`+`). Lance `terraform apply` pour réparer.

### Étape 6 : oublier puis importer

```bash
terraform state rm proxmox_download_file.debian
terraform plan
```

**Tu dois voir :** le plan veut **créer** le fichier, alors qu'il existe sur Proxmox.
Terraform l'a « oublié », le fichier n'a pas été touché.

Maintenant, ajoute un bloc `import` pour le ré-adopter, puis `terraform plan`.

**Tu dois voir :** `1 to import`... et probablement `1 to destroy` avec `-/+` et
`# forces replacement`. **C'est normal** : relis la section 6 de « Comprendre ».

Ajoute à la ressource un `lifecycle` qui ignore les changements de `url`, plus
l'argument `overwrite = false` (pour que le provider ne compare pas la taille du fichier
avec celle de l'URL). Relance `terraform plan`.

**Tu dois voir :** `Plan: 1 to import, 0 to add, 1 to change, 0 to destroy.` Le `change`
porte uniquement sur des réglages internes du provider (`overwrite`, `verify`...) : sans
danger. Applique, puis vérifie que `terraform plan` affiche `No changes.`
Une fois l'import fait, tu peux **supprimer le bloc `import`** du code : il ne sert qu'une fois.

### Étape 7 : protéger

Ajoute `prevent_destroy = true` dans le `lifecycle`, puis essaie `terraform destroy`.

**Tu dois voir :** une erreur `Instance cannot be destroyed`. Garde cette protection
pour la suite : on aura besoin de cette image dans tous les chapitres suivants.

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- Étape 1 : la doc de `proxmox_download_file` contient un exemple avec `content_type = "import"`.
- Étape 6 : l'ID du fichier, tu l'as vu à l'étape 3. Le format d'import ajoute le nom du nœud devant.
</details>

<details><summary>🟡 Indice 2 : les éléments exacts</summary>

- Output : `proxmox_download_file.debian.id` (pas de `data.` : c'est une ressource).
- ID d'import : `"pve/local:import/debian-13-genericcloud-amd64.qcow2"`.
- `ignore_changes` prend une **liste de noms d'arguments, sans guillemets** : `[url]`.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```hcl
resource "proxmox_download_file" "debian" {
  content_type = "___"
  datastore_id = "___"
  node_name    = var.___
  url          = "___"
  overwrite    = ___          # étape 6

  lifecycle {                 # étapes 6 et 7
    ignore_changes  = [___]
    prevent_destroy = ___
  }
}

import {                      # étape 6, à supprimer après l'apply
  to = ___.___
  id = "___/___"
}

output "debian_image_id" {
  value = ___
}
```
</details>

## Erreurs fréquentes

| Message | Cause | Solution |
|---------|-------|----------|
| `storage 'local' does not support content-type 'import'` | le stockage n'accepte pas ce type | dans le lab c'est configuré ; sinon : Datacenter → Storage → local → Content |
| `file already exists` / `refusing to override existing file` | le fichier existe déjà mais n'est pas dans le state | c'est le cas de l'étape 6 : importe-le |
| Le plan veut recréer après import (`-/+`, `forces replacement`) | un argument ne peut pas être relu depuis l'API | `lifecycle { ignore_changes = [...] }` sur cet argument |
| `Instance cannot be destroyed` | `prevent_destroy = true` | c'est voulu ; retire-le si tu veux vraiment détruire |
| Tu as fait `vagrant snapshot restore` et le plan est incohérent | le state décrit un monde qui n'existe plus | `terraform plan -refresh-only` puis `apply -refresh-only` pour aligner le state |

## Questions de contrôle

1. Tu perds ton fichier de state. Que se passe-t-il au prochain `apply` ?
2. Pourquoi `-/+` est-il dangereux sur une VM et sans danger sur ce fichier ?
3. Différence entre `terraform state rm` et `terraform destroy -target=...` ?
4. Pourquoi Terraform voulait-il re-télécharger le fichier après l'import ?

<details><summary>Réponses</summary>

1. Terraform ne sait plus qu'il gère ces objets : il essaie de tout recréer, et ça
   échoue (« existe déjà ») ou ça crée des doublons. Il faudrait tout ré-importer.
2. Sur une VM, la destruction efface son disque et ses données. Le fichier image, lui,
   se re-télécharge à l'identique.
3. `state rm` fait **oublier** l'objet à Terraform, l'objet réel reste intact.
   `destroy -target` **supprime** l'objet réel.
4. Parce que l'URL n'est pas stockée par Proxmox : Terraform ne peut pas la relire et
   croit qu'elle a changé. Or changer l'URL force le remplacement.
</details>
