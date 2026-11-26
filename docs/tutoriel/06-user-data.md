# 6. User-data personnalisé

## Ce que tu vas apprendre

- Fournir **ton propre** user-data à la place de celui généré par Proxmox.
- Envoyer un fichier sur Proxmox avec Terraform (un « snippet »).
- Générer du texte avec `templatefile()` (et l'alternative `yamlencode()`).
- Installer et activer l'agent QEMU, puis récupérer les IP de la VM.

Prérequis : chapitre 5 terminé, et ton brouillon `docs/notes/cloud-config-brouillon.yaml` du chapitre 4.

## Comprendre

### 1. Pourquoi un user-data personnalisé ?

Le bloc `initialization` (chapitre 5) génère un user-data simple : un utilisateur, une
clé, un hostname. Pour **installer des paquets, écrire des fichiers ou lancer des
commandes**, il faut écrire le user-data toi-même.

### 2. Comment ça marche : le snippet

```text
 ton poste                         Proxmox                            VM
 ─────────                         ───────                            ──
 templates/user-data.yaml.tftpl
        │ templatefile()
        ▼
 texte YAML rendu   ── SSH ──►  /var/lib/vz/snippets/vm-xxx.yaml
                                   id : local:snippets/vm-xxx.yaml
                                        │ user_data_file_id
                                        ▼
                                CD-ROM cloud-init :
                                  user-data      = TON snippet
                                  network-config = généré (ip_config)  ───►  cloud-init
                                  meta-data      = généré
```

Deux ressources :
1. `proxmox_virtual_environment_file` envoie le texte sur Proxmox, dans un stockage qui
   accepte le contenu `snippets` (dans le lab : `local`).
2. Dans la VM, `initialization` → `user_data_file_id` pointe vers ce fichier.

**Pourquoi SSH ?** L'API Proxmox ne permet pas d'envoyer un snippet. Le provider se
connecte donc en SSH sur le nœud pour déposer le fichier. Dans le lab, c'est déjà
configuré par les variables `PROXMOX_VE_SSH_USERNAME` et `PROXMOX_VE_SSH_PASSWORD` de
`.proxmox.env`.

### 3. Ce qui change dans le bloc `initialization`

Avec ton propre user-data, **tout** le user-data généré par Proxmox est remplacé :

| Élément | Toujours géré par Proxmox ? |
|---------|-----------------------------|
| `ip_config`, `dns` | ✅ oui : ils vont dans `network-config`, pas dans `user-data` |
| `user_account` (utilisateur, clés) | ❌ non : **à mettre dans ton YAML** |
| le hostname | ❌ non : **à mettre dans ton YAML** (`hostname:`) |
| `upgrade` | ❌ non : c'est ton YAML qui décide (`package_upgrade:`) |

Donc : retire `user_account` et `upgrade` de ta VM, et mets l'équivalent dans le YAML.

### 4. templatefile() : un fichier modèle avec des trous

```hcl
templatefile("chemin/du/modele.tftpl", { variable1 = "valeur", liste = ["a", "b"] })
```

Dans le modèle, la syntaxe est :

| Syntaxe | Effet |
|---------|-------|
| `${variable1}` | insère une valeur |
| `%{ for x in liste ~}` … `%{ endfor ~}` | répète un morceau pour chaque élément |
| `%{ if condition ~}` … `%{ endif ~}` | morceau conditionnel |
| `~` | supprime le retour à la ligne à côté (évite les lignes vides) |

Exemple neutre, un fichier `motd.tftpl` :

```text
Bienvenue sur ${nom}
Services installés :
%{ for s in services ~}
  - ${s}
%{ endfor ~}
```

`templatefile("motd.tftpl", { nom = "web", services = ["nginx", "php"] })` donne :

```text
Bienvenue sur web
Services installés :
  - nginx
  - php
```

Teste toujours le rendu dans `terraform console` **avant** de l'envoyer :

```text
> templatefile("templates/user-data.yaml.tftpl", { hostname = "x", ... })
```

`${path.module}` vaut le dossier du code : on écrit
`templatefile("${path.module}/templates/...", ...)` pour que le chemin marche d'où qu'on lance Terraform.

### 5. L'alternative : yamlencode()

Les espaces comptent en YAML, et un modèle mal indenté casse tout. Autre approche :
construire le user-data comme un **objet Terraform** et le convertir :

```hcl
"#cloud-config\n${yamlencode({
  hostname = "web"
  packages = ["htop", "curl"]
})}"
```

Aucune erreur d'indentation possible. En revanche, c'est moins lisible pour un gros
fichier. Choisis l'une ou l'autre méthode : les deux sont utilisées en entreprise.

### 6. L'agent QEMU, enfin

Maintenant que ton YAML **installe et démarre** `qemu-guest-agent`, tu peux écrire
`agent { enabled = true }`. Le provider attend alors que l'agent réponde, puis remplit
l'attribut `ipv4_addresses` avec les IP de la VM. C'est une **liste de listes** (une
liste d'IP par carte réseau, la première étant `lo`) :

```text
ipv4_addresses = [["127.0.0.1"], ["192.168.56.100"]]
```

## Pas à pas

### Étape 1 : le modèle

Crée `terraform/templates/user-data.yaml.tftpl` à partir de ton brouillon du chapitre 4.
Remplace les valeurs en dur par des variables de modèle : `hostname`, `username`,
`ssh_key`, et `packages` (une liste). Ajoute `hostname: ${hostname}` en haut du YAML.

### Étape 2 : tester le rendu

```text
terraform console
> templatefile("templates/user-data.yaml.tftpl", { hostname = "vm-test-01", username = "admin", ssh_key = "ssh-ed25519 AAAA...", packages = ["htop", "curl", "qemu-guest-agent"] })
```

**Tu dois voir :** un YAML propre, qui commence par `#cloud-config`, sans lignes vides
bizarres, avec les paquets alignés. Si l'indentation est fausse, corrige le modèle
(regarde les `~`).

### Étape 3 : le snippet

Crée une ressource `proxmox_virtual_environment_file` nommée `user_data_test` :
- `content_type = "snippets"`, `datastore_id = "local"`, ton nœud ;
- un bloc `source_raw` avec `data` (le rendu du modèle) et `file_name` (par exemple
  `"vm-test-01-user-data.yaml"`).

`terraform apply`, puis sur Proxmox : `cat /var/lib/vz/snippets/vm-test-01-user-data.yaml`.

**Tu dois voir :** ton YAML rendu.

### Étape 4 : brancher le snippet sur la VM

Dans ta VM :
- `initialization` : ajoute `user_data_file_id`, et **retire** `user_account` et `upgrade` ;
- `agent { enabled = true }`.

Ajoute un output `vm_test_agent_ips` avec l'attribut `ipv4_addresses` de la VM.

Lance `terraform plan` et lis-le : la VM est-elle modifiée sur place ou remplacée ?

### Étape 5 : repartir sur une VM neuve

cloud-init ne rejoue proprement que sur une machine neuve. Recrée la VM :

```bash
terraform apply -replace=proxmox_virtual_environment_vm.test
```

`-replace` force la destruction puis la recréation d'une ressource précise.

**Tu dois voir :** l'apply dure plus longtemps qu'avant (1 à 3 minutes) : le provider
attend que l'agent réponde. Puis ton output affiche les IP.

### Étape 6 : vérifier

```bash
ssh-keygen -R 192.168.56.100
ssh admin@192.168.56.100
```

Dans la VM :

```bash
cloud-init status --long
sudo cloud-init schema --system
which htop curl
systemctl is-active qemu-guest-agent
timedatectl | grep "Time zone"
```

Sur Proxmox : `qm agent <vmid> ping` (aucune sortie = succès) puis
`qm agent <vmid> network-get-interfaces`.

**Tu dois voir :** `status: done` (cette fois sans le `degraded` causé par Proxmox, puisque
c'est **ton** YAML), un schéma valide, les paquets installés, l'agent `active`, le bon fuseau horaire.

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- La doc de `proxmox_virtual_environment_file` a un exemple « snippets » avec `source_raw`.
- La référence au snippet dans la VM, c'est son `.id`, comme pour l'image au chapitre 5.
- Pour la clé SSH dans le modèle : passe `trimspace(file("~/.ssh/id_ed25519.pub"))` comme valeur de `ssh_key`.
</details>

<details><summary>🟡 Indice 2 : les éléments exacts</summary>

- Dans le modèle, la liste de paquets :

  ```text
  packages:
  %{ for p in packages ~}
    - ${p}
  %{ endfor ~}
  ```

- Dans la VM : `user_data_file_id = proxmox_virtual_environment_file.user_data_test.id`.
- L'IP de la 2e carte (la première est `lo`) : `proxmox_virtual_environment_vm.test.ipv4_addresses[1][0]`.
  Pour commencer, affiche simplement la liste entière.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```yaml
#cloud-config
hostname: ${___}
manage_etc_hosts: true

users:
  - name: ${___}
    groups: [sudo]
    shell: /bin/bash
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    ssh_authorized_keys:
      - ${___}

ssh_pwauth: false
timezone: Europe/Paris

package_update: true
packages:
%{ for p in ___ ~}
  - ${p}
%{ endfor ~}

runcmd:
  - [ systemctl, enable, --now, ___ ]
```

```hcl
locals {
  user_data_test = templatefile("${path.module}/templates/___", {
    hostname = "___"
    username = "___"
    ssh_key  = ___
    packages = [___]
  })
}

resource "proxmox_virtual_environment_file" "user_data_test" {
  content_type = "___"
  datastore_id = "___"
  node_name    = var.___

  source_raw {
    data      = local.___
    file_name = "___"
  }
}

# dans la VM :
#   agent { enabled = ___ }
#   initialization {
#     ...
#     user_data_file_id = ___
#   }
```
</details>

## Pour aller plus loin

- Ajoute un paquet au modèle, puis `terraform plan`. Que propose Terraform pour le snippet ?
  Pour la VM ? Applique, puis connecte-toi : le paquet est-il installé ? Pourquoi ?
  (Indice : l'ID du snippet a-t-il changé ? La VM a-t-elle redémarré ?)
- Pour qu'un changement de user-data se propage, une astuce courante consiste à mettre
  une empreinte du contenu dans le nom du fichier :
  `file_name = "vm-test-01-${substr(sha256(local.user_data_test), 0, 8)}.yaml"`.
  Réessaie l'expérience précédente : que change le plan ?
- Réécris ton modèle avec `yamlencode()` à la place de `templatefile()`. Lequel préfères-tu ?

## Erreurs fréquentes

| Message ou symptôme | Cause | Solution |
|---------------------|-------|----------|
| `failed to open SSH client` / `unable to authenticate` | le provider n'arrive pas en SSH sur le nœud | `source ../.proxmox.env` (variables `PROXMOX_VE_SSH_*`) ; test : `ssh root@192.168.56.20` |
| `storage 'local' does not support content type 'snippets'` | le contenu snippets n'est pas activé | dans le lab, c'est fait ; sinon Datacenter → Storage → local → Content |
| `Invalid template interpolation value` | une variable du modèle n'est pas passée à `templatefile` | chaque `${x}` du modèle doit exister dans l'objet passé |
| `apply` bloqué « Still creating » puis erreur de timeout | l'agent ne démarre jamais (paquet absent, `runcmd` faux, YAML invalide) | console `qm terminal`, puis `cloud-init status --long` et `/var/log/cloud-init-output.log` |
| connexion SSH refusée, alors que la VM répond au ping | l'utilisateur n'est pas créé (YAML invalide, ou `user_account` attendu à tort) | `sudo cloud-init schema --system` via la console ; `qm cloudinit dump <id> user` |
| le hostname reste `debian` ou `localhost` | `hostname:` absent de ton YAML | ajoute-le : Proxmox ne le génère plus pour toi |
| tu changes le modèle mais rien ne change dans la VM | même ID de snippet, pas de redémarrage, cloud-init déjà passé | `-replace` sur la VM (voir « Pour aller plus loin ») |

## Questions de contrôle

1. Pourquoi le provider a-t-il besoin de SSH pour les snippets ?
2. Pourquoi faut-il mettre le hostname et l'utilisateur dans ton YAML, mais pas l'IP ?
3. Pourquoi l'`apply` dure-t-il plus longtemps quand l'agent est activé ?
4. Que fait `terraform apply -replace=...` ? Quand l'utiliser ?

<details><summary>Réponses</summary>

1. L'API Proxmox ne permet pas d'envoyer un snippet : le provider dépose le fichier par SSH.
2. Ton snippet remplace **tout** le user-data généré (qui contenait l'utilisateur et le
   hostname). L'IP, elle, est dans `network-config`, toujours généré depuis `ip_config`.
3. Le provider attend que l'agent réponde (et donne les IP), ce qui suppose que
   cloud-init ait installé et démarré le paquet.
4. Il force la destruction puis la recréation d'une ressource, même si rien n'a changé
   dans le code. Utile quand un changement ne peut s'appliquer qu'à une machine neuve
   (cloud-init), ou pour repartir d'un état propre.
</details>
