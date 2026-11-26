# 10. Vers la prod

Ce chapitre est différent : moins de pas à pas, plus de décisions. C'est ce qui sépare un
lab d'une infra sur laquelle tu peux compter. Chaque partie a un **exercice**, et le
chapitre se termine par un **exercice final** sans aide.

## Ce que tu vas apprendre

- Mettre le state à l'abri, partagé et verrouillé.
- Séparer les environnements.
- Créer un jeton Proxmox avec le **moindre privilège**.
- Gérer les secrets proprement.
- Les garde-fous : TLS, plan sauvegardé, CI, protection, sauvegardes.
- Reprendre une infra existante.

---

## 1. Le state distant (backend)

### Comprendre

Un state local, sur ton poste :
- se **perd** (disque, `rm` malheureux) → Terraform ne sait plus ce qu'il gère ;
- ne se **partage** pas (un autre poste, la CI) ;
- n'est pas **verrouillé** : deux `apply` simultanés le corrompent.

Un **backend distant** stocke le state ailleurs, avec un verrou pendant les opérations.

| Backend | Pour qui |
|---------|----------|
| `s3` (AWS, MinIO, Garage, Backblaze...) | le plus répandu ; verrou natif avec `use_lockfile = true` |
| `pg` (PostgreSQL) | si tu as déjà une base |
| `http` (GitLab) | si ton code est sur GitLab : GitLab stocke et verrouille le state |

Le backend se configure dans le bloc `terraform`. Les identifiants **ne s'y écrivent pas** :
ils passent par les variables d'environnement (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` pour S3).

Exemple de backend S3 vers un MinIO (à adapter) :

```hcl
terraform {
  backend "s3" {
    bucket = "tfstate"
    key    = "lab/terraform.tfstate"   # un chemin par projet et environnement
    region = "us-east-1"               # obligatoire mais ignoré par MinIO

    endpoints      = { s3 = "http://IP_DU_MINIO:9000" }
    use_path_style = true              # MinIO : bucket dans le chemin, pas dans le nom d'hôte

    skip_credentials_validation = true # pas de vérification « à la AWS »
    skip_requesting_account_id  = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_s3_checksum            = true

    use_lockfile = true                # verrou par fichier .tflock
  }
}
```

Migrer un state local existant : ajoute le bloc `backend`, puis `terraform init -migrate-state`.
Terraform copie le state local vers le backend.

### Exercice

1. Dans un **projet Terraform séparé** (`terraform-infra-base/` par exemple), crée une VM
   `minio` (ton module !) avec MinIO installé par cloud-init (binaire ou conteneur).
   Pourquoi un projet séparé ? Parce que le stockage du state ne peut pas être géré par le
   projet dont il stocke le state (l'œuf et la poule).
2. Crée un bucket `tfstate` (console MinIO ou `mc`).
3. Migre le state de `terraform/` vers MinIO. Vérifie que `terraform.tfstate` local n'est plus utilisé.
4. Lance un `terraform apply` long dans un terminal et un `terraform plan` dans un autre :
   observe le message de verrou.

---

## 2. Séparer les environnements

### Comprendre

```text
terraform/
├── modules/vm/                  ← le code réutilisable, versionné
└── environments/
    ├── lab/                     ← un module racine par environnement
    │   ├── main.tf              ← appelle ../../modules/vm
    │   ├── backend.tf           ← key = "lab/terraform.tfstate"
    │   └── terraform.tfvars
    └── prod/
        ├── main.tf
        ├── backend.tf           ← key = "prod/terraform.tfstate"
        └── terraform.tfvars
```

Chaque environnement a **son** state, **son** jeton, **ses** variables. Un `apply` dans
`lab/` ne peut physiquement pas toucher la prod.

> Tu verras aussi les **workspaces** Terraform (`terraform workspace new prod`). Ils
> partagent le même code et le même backend : pratique pour des copies identiques, mais
> moins sûr pour séparer lab et prod. Préfère des dossiers séparés.

### Exercice

Réorganise ton dépôt selon ce schéma, avec un environnement `lab` qui reproduit ton
infra actuelle. N'oublie pas les blocs `moved` si des adresses changent, et vérifie
qu'après migration, `plan` affiche `No changes`.

---

## 3. Un jeton au moindre privilège

### Comprendre

Le jeton du lab a le rôle `Administrator` : s'il fuit, l'attaquant possède tout le
Proxmox. En prod, on crée :
- un **utilisateur** dédié (`terraform@pve`) ;
- un **rôle personnalisé** contenant uniquement les privilèges nécessaires ;
- un **jeton** avec `privsep` (privilèges séparés de l'utilisateur) et une **date d'expiration** ;
- des **ACL** limitées aux chemins utiles (`/vms`, `/storage/local-lvm`, `/sdn/...`) plutôt que `/`.

Les privilèges Proxmox sont nommés par famille : `VM.*` (VM), `Datastore.*` (stockage),
`SDN.*` (réseau SDN), `Sys.*` (système du nœud), etc. La liste complète est dans
Datacenter → Permissions → Roles, ou avec `pveum role list`.

### La méthode pour trouver les privilèges minimaux

Plutôt que deviner, on **itère** :

1. crée un rôle presque vide (par exemple `VM.Audit`, `Datastore.Audit`, `Sys.Audit`) ;
2. lance `terraform apply` ;
3. lis l'erreur : Proxmox indique exactement ce qui manque, par exemple
   `Permission check failed (/vms/100, VM.Config.Cloudinit)` ;
4. ajoute ce privilège au rôle, et recommence.

Note chaque privilège ajouté **et pourquoi**. La doc du provider bpg contient aussi un
exemple de rôle à la page d'accueil : compare avec ta liste.

Commandes utiles (sur le nœud) :

```bash
pveum role add TerraformRole -privs "VM.Audit,Datastore.Audit,Sys.Audit"
pveum role modify TerraformRole -privs "VM.Audit,Datastore.Audit,Sys.Audit,VM.Allocate" # remplace la liste
pveum user add terraform-prod@pve
pveum acl modify / -user terraform-prod@pve -role TerraformRole
pveum user token add terraform-prod@pve tf --privsep 1 --expire $(date -d '+90 days' +%s)
pveum acl modify / -token 'terraform-prod@pve!tf' -role TerraformRole   # avec privsep, le jeton a ses propres ACL
pveum user permissions terraform-prod@pve      # vérifier les droits effectifs
```

### Exercice

Crée `terraform-prod@pve` et son rôle minimal par itération. Ton projet `lab` doit
fonctionner entièrement avec ce jeton : téléchargement d'image, template, snippets (SSH,
voir plus bas), VM clonées, SDN. Écris la liste finale dans `docs/notes/privileges.md`,
avec une justification pour chaque privilège.

**SSH** : en prod, évite root avec un mot de passe. Le provider accepte un utilisateur SSH
dédié avec une clé (bloc `ssh` du provider, `PROXMOX_VE_SSH_USERNAME` et l'agent SSH
`PROXMOX_VE_SSH_AGENT=true`). Cet utilisateur doit pouvoir écrire dans le dossier des
snippets : à toi de trouver comment, de la façon la plus restreinte possible.

---

## 4. Les secrets

### Comprendre

| Secret | Où il ne doit **jamais** être | Où le mettre |
|--------|-------------------------------|--------------|
| jeton API Proxmox | dans un `.tf`, dans Git | variable d'environnement chargée depuis un coffre |
| identifiants du backend | dans le bloc `backend` | variables d'environnement |
| mots de passe de VM | dans un `.tf` | `sensitive` + coffre, ou mieux : uniquement des clés SSH |

Outils courants, du plus simple au plus complet :
- **`pass`** ou un gestionnaire de mots de passe en CLI, plus un petit script qui exporte les variables ;
- **direnv** : charge automatiquement un `.envrc` en entrant dans le dossier (le `.envrc`
  lit les secrets depuis `pass`, il n'en contient pas) ;
- **SOPS** (+ age) : chiffre des fichiers (`secrets.enc.yaml`) que tu peux commiter ; le
  provider Terraform `carlpett/sops` les déchiffre au `plan` ;
- **Vault / OpenBao** : un serveur de secrets complet (lourd pour un homelab).

Rappel : `sensitive = true` masque **l'affichage**, pas le state. Le state doit donc
être stocké chiffré et avec un accès restreint.

### Exercice

Remplace ton `.proxmox.env` en clair par la solution de ton choix (`pass` + direnv, ou SOPS).
Vérifie avec `git log -p | grep -i token` qu'aucun secret n'a jamais été commité. Si
c'est le cas : **révoque le jeton** (le retirer de l'historique ne suffit pas, il a pu être copié).

---

## 5. Les garde-fous

### TLS

`insecure = true` accepte n'importe quel certificat : quelqu'un sur le réseau peut se faire
passer pour ton Proxmox et récupérer ton jeton. En prod, Proxmox doit avoir un vrai
certificat :
- **ACME / Let's Encrypt** intégré à Proxmox (Datacenter → ACME), avec un challenge DNS si
  le serveur n'est pas exposé ;
- ou ta propre autorité de certification, ajoutée au magasin de confiance de ton poste et de la CI.

Puis `PROXMOX_VE_INSECURE=false` (ou rien du tout).

### Plan sauvegardé

```bash
terraform plan -out=plan.tfplan     # calcule et enregistre
terraform show plan.tfplan          # relire tranquillement
terraform apply plan.tfplan         # applique EXACTEMENT ce plan, sans recalculer
```

Si l'infra a changé entre-temps, `apply` refuse : tu n'appliques jamais autre chose que
ce que tu as relu.

### Protection

- `lifecycle { prevent_destroy = true }` sur les VM qui portent des données ;
- l'option Proxmox `protection = true` sur la VM (empêche la suppression même depuis l'interface) ;
- lis **chaque** `-/+` et chaque `forces replacement` avant d'appliquer.

### CI

À chaque merge request : `terraform fmt -check`, `terraform validate`, `tflint` (linter
avec des règles de bonnes pratiques), puis `terraform plan` dont la sortie est postée en
commentaire. L'`apply` se fait après relecture et merge, idéalement par la CI elle-même
(avec son propre jeton).

### Sauvegardes

**Terraform recrée des VM, pas des données.** Une base de données détruite par un mauvais
`apply` ne revient pas avec un `apply`. Il faut des sauvegardes Proxmox : `vzdump` planifié,
ou mieux **Proxmox Backup Server**. Le provider sait même configurer les jobs
(`proxmox_backup_job`).

### Exercice

1. Ajoute `prevent_destroy` sur ta VM `db` et vérifie qu'un `destroy` est refusé.
2. Écris un `Makefile` avec `fmt`, `validate`, `plan` (avec `-out`) et `apply` (qui applique le fichier de plan).
3. Installe `tflint` et corrige ce qu'il signale.
4. **(Bonus)** Pipeline CI (GitLab CI ou GitHub Actions) avec fmt, validate et plan.

---

## 6. Reprendre l'existant

### Comprendre

Ton futur homelab aura probablement des VM créées à la main. Les blocs `import` (chapitre 3)
permettent de les adopter. Terraform peut même écrire un premier jet du code :

```bash
# 1. un bloc import { to = proxmox_virtual_environment_vm.ancienne  id = "pve/105" }
#    (vérifie le format d'ID dans la doc de la ressource, section Import)
# 2. génère le code correspondant :
terraform plan -generate-config-out=generated.tf
```

Le fichier généré est **brut** : toutes les valeurs sont en dur, parfois avec des
attributs inutiles. Nettoie-le, range-le dans ton module, et vérifie que `plan` affiche
`No changes` (ou seulement des `~` que tu comprends) **avant** tout `apply`.

### Exercice

Avec l'interface web, crée une VM « à la main » (ou utilise ton `template-deb13`, vmid 999).
Importe-la dans Terraform avec `-generate-config-out`, nettoie le code, et obtiens un plan
sans destruction.

---

## Exercice final : sans aide

1. `vagrant destroy -f && vagrant up` : un Proxmox tout neuf.
2. Avec **uniquement** ton dépôt Git et tes secrets, reconstruis tout :
   - le projet de base : MinIO pour le state ;
   - le jeton restreint (créé à la main ou par un script : à toi de choisir et de justifier) ;
   - l'environnement `lab` : image, template, réseaux (bridge et SDN), VM `web`, `db`,
     `monitoring`, `app`, avec state distant et secrets hors Git.
3. Une seule commande par projet (`make apply`). Chronomètre.
4. Écris `docs/notes/retour-experience.md` : ce qui a cassé, pourquoi, ce que tu as corrigé.

Puis demande-moi une **revue complète** du dépôt, comme le ferait un collègue avant une
mise en prod.

## Questions de contrôle

1. Deux personnes lancent `apply` en même temps avec un state sur S3 sans verrou. Que se passe-t-il ?
2. Pourquoi Terraform ne remplace-t-il pas une sauvegarde ?
3. Comment trouves-tu les privilèges Proxmox minimaux pour ton jeton ?
4. Que fais-tu si `plan` propose de détruire une VM de prod que tu n'as pas touchée ?
5. Pourquoi le stockage du state ne peut-il pas être géré par le projet dont il stocke le state ?

<details><summary>Réponses</summary>

1. Chacun part du même state, et le dernier qui écrit écrase le travail de l'autre : le
   state ne reflète plus la réalité (ressources orphelines ou doublons).
2. Il recrée l'**enveloppe** (VM, disques vides, config), pas les données contenues.
3. Par itération : un rôle presque vide, `apply`, lire `Permission check failed (chemin, privilège)`,
   ajouter le privilège, recommencer ; puis comparer avec la doc du provider.
4. **Ne pas appliquer.** Chercher la cause : `forces replacement` (quel argument ?), dérive
   (`plan -refresh-only`), mise à jour du provider qui change un défaut, adresse modifiée
   sans `moved`. Corriger (code, `ignore_changes`, `moved`) jusqu'à un plan sans destruction.
5. Pour créer ou modifier le MinIO, Terraform aurait besoin du state... stocké dans ce
   même MinIO. Si celui-ci est en panne ou détruit, on ne peut plus rien faire. Le socle
   (stockage du state) se gère à part, avec un state local bien sauvegardé ou à la main.
</details>
