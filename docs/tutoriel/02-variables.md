# 2. Variables, outputs, locals

## Ce que tu vas apprendre

- Paramétrer ton code au lieu d'écrire les valeurs en dur.
- Typer et valider les entrées pour détecter les erreurs **avant** de toucher l'infra.
- Calculer des valeurs avec `locals`, des fonctions et des expressions `for`.
- Utiliser `terraform console` comme bac à sable.

## Comprendre

### 1. Les trois sortes de « valeurs nommées »

Imagine ton dossier Terraform comme une **fonction** :

```text
      variables            locals              outputs
   (paramètres)  ──►  (calculs internes)  ──►  (valeurs de retour)
   var.xxx            local.xxx                terraform output xxx
```

| Élément | Déclaration | Utilisation | Qui fixe la valeur ? |
|---------|-------------|-------------|---------------------|
| variable | `variable "nom" {...}` | `var.nom` | l'utilisateur |
| local | `locals { nom = ... }` | `local.nom` (sans « s » !) | ton code |
| output | `output "nom" {...}` | `terraform output nom` | ton code |

### 2. Déclarer une variable

```hcl
variable "taille_disque" {
  description = "Taille du disque système en Go"   # documente : à quoi ça sert
  type        = number                             # refuse tout ce qui n'est pas un nombre
  default     = 10                                 # optionnel : sans default, la variable est obligatoire
}
```

Sans `default`, Terraform demande la valeur au moment du `plan` (et en CI, il échoue).

### 3. Les types

| Type | Exemple de valeur |
|------|-------------------|
| `string` | `"pve"` |
| `number` | `2048` |
| `bool` | `true` |
| `list(string)` | `["a", "b"]` (ordonnée, accès par index : `var.x[0]`) |
| `map(number)` | `{ web = 2, db = 4 }` (accès par clé : `var.x["web"]`) |
| `object({...})` | une structure avec des champs nommés et typés |

Un objet, c'est comme une fiche avec des champs imposés :

```hcl
variable "serveur" {
  type = object({
    nom = string
    cpu = number
    ssd = optional(bool, false)   # champ facultatif, false par défaut
  })
}
# utilisation : var.serveur.nom, var.serveur.cpu
```

### 4. Valider une variable

Le bloc `validation` refuse une valeur absurde **avant** tout appel à l'API :

```hcl
variable "environnement" {
  type = string
  validation {
    condition     = contains(["lab", "prod"], var.environnement)
    error_message = "environnement doit valoir lab ou prod."
  }
}
```

`condition` doit renvoyer `true` (valeur acceptée) ou `false` (refusée, et le message s'affiche).

Pour tester une opération qui peut **planter** (par exemple analyser un CIDR mal écrit),
on l'entoure de `can()` : `can(expression)` renvoie `true` si l'expression marche et
`false` si elle provoque une erreur, au lieu de planter.

### 5. Donner une valeur aux variables

Du plus faible au plus fort (le dernier gagne) :

```text
default  <  TF_VAR_nom (env)  <  terraform.tfvars  <  *.auto.tfvars  <  -var-file=...  <  -var 'nom=...'
```

Un fichier `terraform.tfvars` ressemble à ça (pas de mot-clé `variable`, juste des affectations) :

```hcl
taille_disque = 20
environnement = "lab"
```

### 6. Les locals et les fonctions

`locals` sert à **nommer un calcul** pour ne pas le répéter :

```hcl
locals {
  prefixe    = "${var.environnement}-srv"       # "lab-srv"
  nb_serveurs = 3
}
```

Fonctions dont tu auras besoin (teste-les toutes dans `terraform console`) :

| Fonction | Exemple | Résultat |
|----------|---------|----------|
| `range(debut, fin)` | `range(0, 3)` | `[0, 1, 2]` (fin exclue) |
| `cidrhost(cidr, n)` | `cidrhost("10.0.0.0/24", 5)` | `"10.0.0.5"` |
| `cidrnetmask(cidr)` | `cidrnetmask("10.0.0.0/24")` | `"255.255.255.0"` |
| `split(sep, texte)` | `split("/", "10.0.0.0/24")` | `["10.0.0.0", "24"]` |
| `can(expr)` | `can(cidrhost("nimp", 1))` | `false` |
| `format(...)` | `format("vm-%02d", 7)` | `"vm-07"` |

### 7. Les expressions `for`

Elles transforment une liste en une autre, comme une boucle compacte :

```hcl
[for x in [1, 2, 3] : x * 10]           # [10, 20, 30]
[for n in ["a", "b"] : upper(n)]        # ["A", "B"]
[for i in range(2) : "serveur-${i}"]    # ["serveur-0", "serveur-1"]
```

Lecture : « pour chaque `x` dans la liste, donne-moi `x * 10` ».

### 8. terraform console : ton bac à sable

```bash
terraform console
> cidrhost("192.168.56.0/24", 100)
"192.168.56.100"
> [for i in range(3) : i + 100]
[100, 101, 102]
> exit
```

La console connaît aussi tes variables (`var.xxx`) et tes locals. Prends l'habitude de
**tester chaque expression ici avant de l'écrire dans un fichier**.

## Pas à pas

### Étape 1 : `node_name`

Dans un nouveau fichier `variables.tf`, déclare `node_name` (string, défaut `"pve"`, avec
une description). Remplace `"pve"` partout dans ton code par `var.node_name` (s'il n'y
en a nulle part encore, garde-la pour le chapitre 3).

**Tu dois voir :** `terraform validate` → `Success!`.

### Étape 2 : le réseau du lab

Déclare `lab_network`, un **objet** avec deux champs `cidr` et `gateway` (strings). Pas de
default : on va le donner dans un fichier tfvars.

Crée `terraform.tfvars` :

```hcl
lab_network = {
  cidr    = "192.168.56.0/24"
  gateway = "192.168.56.20"
}
```

### Étape 3 : valider le CIDR

Ajoute un bloc `validation` à `lab_network` qui refuse un `cidr` invalide. Teste d'abord
dans `terraform console` :

```text
> can(cidrhost("192.168.56.0/24", 0))
> can(cidrhost("pas-un-cidr", 0))
```

**Tu dois voir :** `true` puis `false`. Tu as ta condition.

Ensuite :

```bash
terraform plan -var='lab_network={cidr="pas-un-cidr",gateway="x"}'
```

**Tu dois voir :** une erreur `Invalid value for variable` avec **ton** message.

### Étape 4 : calculer des IP

Dans `locals`, crée `vm_ips` : la liste des 3 IP à partir de la 100e adresse du réseau.
Aucune IP écrite en dur : tout vient de `var.lab_network.cidr`.

Construis l'expression **dans la console**, morceau par morceau :
1. `range(3)` donne quoi ?
2. comment obtenir `[100, 101, 102]` ?
3. comment transformer chaque nombre en IP avec `cidrhost` ?

### Étape 5 : l'output

Un output `vm_ips` qui affiche le local. `terraform apply`.

**Tu dois voir :**

```text
vm_ips = [
  "192.168.56.100",
  "192.168.56.101",
  "192.168.56.102",
]
```

### Étape 6 : l'exemple commitable

Crée `terraform.tfvars.example` avec le même contenu que `terraform.tfvars`, mais destiné
à Git. Vérifie avec `git status` : le `.example` apparaît, le `.tfvars` non.

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- Étape 2 : relis la section « Les types », exemple `object({...})`.
- Étape 3 : dans la condition, on accède au champ par `var.lab_network.cidr`.
- Étape 4 : il faut une expression `for` sur `range(...)`, et `cidrhost` à l'intérieur.
</details>

<details><summary>🟡 Indice 2 : les éléments exacts</summary>

- Type de l'étape 2 : `object({ cidr = string, gateway = string })`.
- Condition de l'étape 3 : `can(cidrhost(var.lab_network.cidr, 0))`.
- Étape 4 : `[for i in range(3) : ...]`, et à la place des `...`, un `cidrhost` dont le
  numéro d'hôte vaut `100 + i`.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```hcl
# variables.tf
variable "node_name" {
  description = "___"
  type        = ___
  default     = "___"
}

variable "lab_network" {
  description = "Réseau du lab : CIDR et passerelle"
  type = object({
    cidr    = ___
    gateway = ___
  })

  validation {
    condition     = can(___(var.lab_network.___, 0))
    error_message = "___"
  }
}
```

```hcl
# main.tf (ou locals.tf)
locals {
  vm_ips = [for i in range(___) : cidrhost(___, ___ + i)]
}
```

```hcl
# outputs.tf
output "vm_ips" {
  value = local.___
}
```
</details>

## Pour aller plus loin

- Rends le nombre de VM (3) et le premier numéro (100) paramétrables avec deux variables.
  Ajoute une validation : le dernier numéro ne doit pas dépasser 254.
- Essaie `export TF_VAR_node_name=autre` puis `terraform console` et `var.node_name`.
  Puis `unset TF_VAR_node_name`.

## Erreurs fréquentes

| Message | Cause | Solution |
|---------|-------|----------|
| `Reference to undeclared local value` | tu as écrit `locals.x` | c'est `local.x` (sans s) à l'utilisation |
| `Invalid value for input variable ... object required` | la valeur ne respecte pas le type | compare ta valeur avec le `type` déclaré, champ par champ |
| Terraform te demande une valeur interactivement | variable sans default et sans valeur fournie | ajoute-la dans `terraform.tfvars` |
| `Invalid function argument` dans la validation | la fonction plante au lieu de renvoyer false | entoure-la de `can(...)` |
| `Variables not allowed` | variable utilisée dans un `default` ou dans le bloc `terraform {}` | ces endroits n'acceptent que des valeurs fixes |

## Questions de contrôle

1. Une variable `sensitive = true` est-elle protégée dans le fichier de state ?
2. Quand préférer `locals` à une `variable` ?
3. Comment passer une variable sans fichier et sans la taper dans la commande ?
4. Que renvoie `range(2, 5)` ?

<details><summary>Réponses</summary>

1. Non. `sensitive` masque la valeur **à l'affichage** (plan, apply), mais elle est écrite
   en clair dans le state. D'où l'importance de protéger le state en prod (chapitre 10).
2. Quand la valeur est calculée par le code ou ne doit pas être modifiée par
   l'utilisateur. Une variable est une **entrée**, un local est un **détail interne**.
3. Avec une variable d'environnement `TF_VAR_<nom>`.
4. `[2, 3, 4]` (la fin est exclue).
</details>
