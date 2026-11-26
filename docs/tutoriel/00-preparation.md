# 0. Préparer son poste de travail

## Ce que tu vas apprendre

- Revenir en arrière en une minute quand tu casses le lab.
- Organiser ton dépôt pour ne jamais commiter de secret.
- Charger les identifiants de l'API dans ton terminal.

## Comprendre

En IaC, tu vas casser des choses, et c'est normal : c'est comme ça qu'on apprend.
Ce qui compte, c'est de pouvoir **revenir en arrière vite** et de **savoir dans quel état tu es**.

### Le snapshot

Un snapshot VirtualBox fige la VM Proxmox **entière** (disques et configuration) à un
instant donné. Si un `apply` casse le réseau de Proxmox, tu restaures en une minute au
lieu de réinstaller pendant 15 minutes.

```
vagrant snapshot save <nom>      # prendre une photo
vagrant snapshot list            # voir les photos
vagrant snapshot restore <nom>   # revenir à la photo (ce qui a été fait après est perdu)
vagrant snapshot delete <nom>    # supprimer une photo
```

⚠️ Après un `restore`, le state Terraform de ton poste ne correspond plus à la réalité :
il croit que des VM existent alors qu'elles ont disparu. On verra au chapitre 3 comment
le gérer. Pour l'instant, retiens qu'après un restore, il faut souvent supprimer
`terraform.tfstate*` pour repartir propre.

### Les variables d'environnement

Le fichier `.proxmox.env` contient des lignes `export PROXMOX_VE_...=...`. La commande
`source` les charge **dans le terminal courant uniquement** :

```bash
cd terraform
source ../.proxmox.env
env | grep PROXMOX_VE_ENDPOINT    # tu dois voir l'URL de l'API
```

Si tu ouvres un nouveau terminal (ou un nouvel onglet), il faut refaire `source`.
C'est la cause n°1 de l'erreur « Missing Proxmox VE API Endpoint ».

### Ce qui ne doit jamais aller dans Git

| Fichier | Pourquoi |
|---------|----------|
| `.proxmox.env`, `*.tfvars` | contiennent des secrets |
| `terraform.tfstate*` | contient des secrets **en clair** et l'état de ton infra |
| `.terraform/` | dossier de cache, se recrée avec `terraform init` |

Ce qui **doit** aller dans Git : les `.tf`, le `.terraform.lock.hcl`, les
`*.tfvars.example` (exemples sans secrets).

## Pas à pas

### Étape 1 : un snapshot propre

Tu as déjà un snapshot `clean` 👍. Vérifie :

```bash
vagrant snapshot list
```
**Tu dois voir :** `clean`.

### Étape 2 : nettoyer `terraform/`

Ton dossier `terraform/` contient un essai avec `null_resource` (un exemple d'un autre
tutoriel). Avant de commencer le chapitre 1 :

1. Dans `terraform/`, lance `terraform destroy` pour que Terraform oublie proprement ce qu'il a créé.
2. Supprime `main.tf`, `terraform.tfstate*`, `.terraform/` et `.terraform.lock.hcl`.
   Tu repars d'un dossier vide.

**Tu dois voir :** `ls -la terraform/` n'affiche plus rien d'autre que `.` et `..`.

### Étape 3 : vérifier le `.gitignore`

```bash
git check-ignore -v .proxmox.env terraform/terraform.tfstate terraform/.terraform
```
**Tu dois voir :** une ligne par fichier, qui indique la règle du `.gitignore`
responsable. Si un fichier n'apparaît pas, il n'est **pas** ignoré : corrige le `.gitignore`.

### Étape 4 : tester l'accès à l'API

```bash
source .proxmox.env
curl -sk -H "Authorization: PVEAPIToken=${PROXMOX_VE_API_TOKEN}" \
  "${PROXMOX_VE_ENDPOINT}api2/json/version"
```
**Tu dois voir :** un JSON contenant `"release":"9.2"`.

### Étape 5 : premier commit propre

Commite le tutoriel et ton `.gitignore`. Avant chaque commit, prends l'habitude de lire
`git status` en entier.

## Erreurs fréquentes

| Symptôme | Cause | Solution |
|----------|-------|----------|
| `curl` affiche `401 No ticket` ou `authentication failure` | le jeton a été régénéré (re-provisioning) | `./scripts/get-api-env.sh` puis `source .proxmox.env` |
| `curl` reste bloqué puis timeout | la VM est éteinte | `vagrant status`, puis `vagrant up` |
| `PROXMOX_VE_API_TOKEN` est vide | `source` pas fait dans ce terminal, ou mauvais chemin | refaire `source` avec le bon chemin |

## Questions de contrôle

1. Quelle est la différence entre `vagrant snapshot restore` et `vagrant destroy && vagrant up` ?
2. Pourquoi le `.terraform.lock.hcl` se commite-t-il, alors que `.terraform/` ne se commite pas ?
3. Tu ouvres un nouveau terminal et Terraform dit « Missing Proxmox VE API Endpoint ». Pourquoi ?

<details><summary>Réponses</summary>

1. `restore` remet la VM dans l'état exact de la photo (Proxmox déjà installé, en une
   minute). `destroy && up` supprime tout et réinstalle depuis zéro (environ 15 min,
   nouveau jeton API).
2. `.terraform/` contient les binaires téléchargés : ils se re-téléchargent. Le lock
   file, lui, enregistre **quelle version exacte** a été choisie, pour que tout le monde
   utilise la même. Sans lui, un `init` sur une autre machine pourrait prendre une autre version.
3. Les variables d'environnement n'existent que dans le terminal où tu as fait `source`.
</details>
