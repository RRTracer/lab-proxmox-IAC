# 4. Comprendre cloud-init

Ce chapitre ne contient **pas de Terraform**. Tu vas créer une VM cloud-init **à la
main**, en ligne de commande sur Proxmox. Pourquoi ? Parce que Terraform ne fait
qu'automatiser ces mêmes étapes : si tu les as faites une fois à la main, tu
comprendras chaque ligne de ton code au chapitre 5, et tu sauras déboguer quand ça
ne marche pas.

## Ce que tu vas apprendre

- Pourquoi une image cloud a besoin de cloud-init.
- Comment Proxmox transmet la configuration à la VM (le lecteur cloud-init).
- Les 3 fichiers : `meta-data`, `user-data`, `network-config`.
- **L'instance-id**, le concept le plus important (et le piège n°1).
- Déboguer cloud-init de l'intérieur de la VM.

Prérequis : avoir fait le chapitre 3 (l'image Debian est dans `local:import`).

## Comprendre

### 1. Le problème

Installer Debian depuis l'ISO (comme ton `template-deb13`), c'est 15 minutes de
questions : langue, disque, utilisateur... Une **image cloud**, c'est un Debian **déjà
installé**, mais **générique** : pas de nom de machine, pas d'utilisateur à toi, pas
d'IP, pas de clé SSH. Il faut la personnaliser au premier démarrage, automatiquement.

C'est le rôle de **cloud-init** : un programme présent dans l'image qui se lance au boot,
cherche sa configuration, et l'applique.

### 2. Où cloud-init trouve sa configuration : les datasources

cloud-init sait lire sa configuration à plusieurs endroits, selon le cloud : métadonnées
AWS, Azure, OpenStack... On appelle ça des **datasources**.

Sur Proxmox, c'est la datasource **NoCloud** : Proxmox fabrique un petit **CD-ROM
virtuel** (étiqueté `cidata`) et le branche sur la VM. C'est le « lecteur cloud-init »
que tu vois dans l'onglet Hardware.

```text
 Proxmox                                   VM (premier boot)
 ┌───────────────────────────┐             ┌────────────────────────────────┐
 │ options de la VM :        │  génère     │ cloud-init :                   │
 │  ciuser, sshkeys,         │ ──────────► │ 1. trouve le CD "cidata"       │
 │  ipconfig0, nameserver... │  un CD-ROM  │ 2. lit les 3 fichiers          │
 └───────────────────────────┘  (ide2)     │ 3. applique : user, IP, clés...│
                                           └────────────────────────────────┘
```

### 3. Les trois fichiers

| Fichier | Contenu | Généré à partir de |
|---------|---------|--------------------|
| `meta-data` | l'identité de la machine : `instance-id` (et parfois le hostname) | calculé par Proxmox |
| `user-data` | ce qu'il faut faire : utilisateurs, clés SSH, paquets, commandes | `--ciuser`, `--sshkeys`, `--cipassword`... |
| `network-config` | IP, masque, passerelle, DNS | `--ipconfig0`, `--nameserver` |

### 4. L'instance-id : LE concept à comprendre

cloud-init doit savoir si c'est le **premier boot** de cette machine ou un simple
redémarrage. Il compare l'`instance-id` du `meta-data` avec celui qu'il a mémorisé
sur le disque (`/var/lib/cloud/`).

| Cas | cloud-init se dit | Il exécute |
|-----|-------------------|------------|
| aucun instance-id mémorisé | « je suis une nouvelle machine » | tout (modules per-instance et per-boot) |
| même instance-id | « simple redémarrage » | seulement les modules per-boot |
| instance-id différent | « on m'a déplacé ou cloné : je suis une **nouvelle** machine » | **tout à nouveau** |

Les modules **per-instance** (une fois par instance-id) sont les plus importants :
création des utilisateurs, `runcmd`, installation des paquets, **génération des clés SSH
de la machine**.

Sur Proxmox, l'`instance-id` est une **empreinte (hash) de la configuration cloud-init**.
Conséquence que tu vas vérifier toi-même dans le pas à pas :

> Si tu modifies une option cloud-init (même juste le DNS) puis que tu redémarres la VM,
> l'instance-id change, cloud-init se croit sur une nouvelle machine, **régénère les clés
> SSH de la VM**, et ton SSH affiche `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`.

**À retenir : cloud-init sert à la naissance d'une VM, pas à sa gestion quotidienne.**
Pour modifier la configuration d'un serveur qui tourne, on utilise Ansible (ou on
recrée la VM, c'est l'approche « immuable »).

### 5. Les étapes du boot

```text
init-local   le réseau n'est PAS encore monté : lit la datasource, écrit la config réseau
   ▼
init         le réseau est monté : hostname, utilisateurs, clés SSH
   ▼
config       modules de configuration : paquets, fichiers, fuseau horaire, NTP...
   ▼
final        runcmd, scripts, message "Cloud-init finished"
```

Le réseau est configuré en premier parce que tout le reste peut en avoir besoin
(installer des paquets, par exemple).

### 6. Le format cloud-config (user-data)

Le `user-data` commence **obligatoirement** par la ligne `#cloud-config`, suivie de YAML.
Chaque clé de premier niveau correspond à un **module** cloud-init. Exemple neutre
(pas celui de l'exercice) :

```yaml
#cloud-config
timezone: Europe/Paris          # module timezone
write_files:                    # module write_files
  - path: /etc/motd
    content: |
      Machine gérée par IaC
runcmd:                         # module runcmd : commandes lancées à la fin
  - [ sh, -c, "echo bonjour > /root/hello" ]
```

Rappels YAML : l'indentation se fait **avec des espaces** (jamais de tabulation), une
liste commence par `- `, et `|` introduit un bloc de texte multiligne.

Liste de tous les modules : <https://cloudinit.readthedocs.io/en/latest/reference/modules.html>

### 7. La boîte à outils de débogage

Dans la VM :

| Commande | Usage |
|----------|-------|
| `cloud-init status --long` | état : `running`, `done`, `error`, et les erreurs |
| `cloud-init status --wait` | attend la fin de cloud-init (pratique dans un script) |
| `sudo cat /var/log/cloud-init-output.log` | la sortie des commandes (runcmd, paquets) : **à lire en premier** |
| `sudo less /var/log/cloud-init.log` | le journal détaillé, module par module |
| `sudo cloud-init query userdata` | le user-data réellement reçu |
| `cloud-init query instance_id` | l'instance-id actuel |
| `sudo cloud-init schema --system` | valide le user-data reçu |
| `sudo cloud-init clean --logs` | oublie tout : au prochain boot, cloud-init repartira de zéro |

Sur Proxmox :

| Commande | Usage |
|----------|-------|
| `qm cloudinit dump <vmid> user` | le user-data que Proxmox va fournir |
| `qm cloudinit dump <vmid> network` | idem pour le réseau |
| `qm cloudinit dump <vmid> meta` | idem pour le meta-data (instance-id) |
| `qm terminal <vmid>` | console série de la VM (quitter : `Ctrl+O`) |

## Pas à pas : une VM cloud-init à la main

On utilise le vmid **8000** et l'IP **192.168.56.150**. Toutes les commandes `qm` se
lancent **sur Proxmox** (`ssh root@192.168.56.20`), sauf indication contraire.

### Étape 1 : envoyer ta clé publique sur Proxmox

Depuis **ton poste** :

```bash
scp ~/.ssh/id_ed25519.pub root@192.168.56.20:/root/ma-cle.pub
```

### Étape 2 : créer une VM vide

```bash
qm create 8000 --name ci-manuel --memory 1024 --cores 1 \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-single --ostype l26
```

**Tu dois voir :** rien (pas d'erreur). Dans l'interface web, la VM 8000 apparaît, sans disque.

### Étape 3 : importer l'image comme disque

```bash
qm set 8000 --scsi0 local-lvm:0,import-from=local:import/debian-13-genericcloud-amd64.qcow2
```

Lecture : « crée un disque `scsi0` sur `local-lvm`, en copiant le contenu de l'image ».
Le `0` signifie « taille : celle de l'image ».

**Tu dois voir :** des lignes `transferred ... (100.00%)` puis `scsi0: successfully created disk`.

### Étape 4 : ajouter le lecteur cloud-init et la console série

```bash
qm set 8000 --ide2 local-lvm:cloudinit --boot order=scsi0 --serial0 socket --vga serial0
qm disk resize 8000 scsi0 10G
```

- `--ide2 local-lvm:cloudinit` : le fameux CD-ROM cloud-init.
- `--boot order=scsi0` : démarrer sur le disque importé.
- `--serial0 socket --vga serial0` : console série (les images cloud affichent leur console dessus).
- `resize` : l'image fait 3 Go, on l'agrandit à 10 Go. cloud-init agrandira la partition
  tout seul au boot (module `growpart`).

### Étape 5 : la configuration cloud-init

```bash
qm set 8000 --ciuser admin --sshkeys /root/ma-cle.pub \
  --ipconfig0 ip=192.168.56.150/24,gw=192.168.56.20 --nameserver 1.1.1.1
```

### Étape 6 : regarder ce que Proxmox a généré

```bash
qm cloudinit dump 8000 meta
qm cloudinit dump 8000 user
qm cloudinit dump 8000 network
```

**Tu dois voir :**
- `meta` : une ligne `instance-id: <une longue empreinte>`. **Note-la.**
- `user` : `#cloud-config`, `hostname: ci-manuel`, `user: admin`, ta clé dans
  `ssh_authorized_keys`, et `package_upgrade: true` (Proxmox l'ajoute par défaut : le
  premier boot fera une mise à jour des paquets, d'où une ou deux minutes de plus).
- `network` : l'IP `192.168.56.150`, le masque, la passerelle, le DNS.

Fais le lien entre chaque option `--xxx` de l'étape 5 et chaque ligne générée.

### Étape 7 : démarrer et regarder le boot

```bash
qm start 8000
qm terminal 8000        # Entrée pour réveiller la console ; Ctrl+O pour quitter
```

**Tu dois voir :** le boot Linux, puis des lignes `cloud-init[...]: ...` : c'est
cloud-init qui travaille. Quitte avec `Ctrl+O`.

### Étape 8 : se connecter et inspecter

Depuis **ton poste**, après une ou deux minutes :

```bash
ssh admin@192.168.56.150
```

Puis, dans la VM :

```bash
cloud-init status --long
cloud-init query instance_id
sudo cat /var/log/cloud-init-output.log | tail -20
df -h /
ping -c1 1.1.1.1
```

**Tu dois voir :**
- `status: done`. Tu verras peut-être `extended_status: degraded done`, avec un
  avertissement `'user' of type string is deprecated` : c'est le user-data généré par
  **Proxmox** qui utilise une ancienne syntaxe. Sans conséquence.
- le **même** instance-id qu'à l'étape 6 ;
- `/` fait environ 10 Go (la partition a été agrandie toute seule) ;
- le ping répond (la VM sort sur Internet grâce au NAT de Proxmox).

### Étape 9 : l'expérience de l'instance-id

Sur **Proxmox**, change seulement le DNS, puis regarde le meta-data :

```bash
qm set 8000 --nameserver 9.9.9.9
qm cloudinit dump 8000 meta
```

**Tu dois voir :** un instance-id **différent** de celui que tu as noté.

La VM tourne encore avec l'ancien DNS. Redémarre-la :

```bash
qm reboot 8000
```

Depuis **ton poste**, reconnecte-toi :

```bash
ssh admin@192.168.56.150
```

**Tu dois voir :** `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`. cloud-init a cru
être sur une nouvelle machine et a **régénéré les clés SSH** de la VM. Ce n'est pas une
attaque, c'est la section 4 de « Comprendre » en action. Corrige avec :

```bash
ssh-keygen -R 192.168.56.150
ssh admin@192.168.56.150
cloud-init query instance_id      # le nouvel instance-id
```

Tu rencontreras **très souvent** cet avertissement en recréant des VM avec Terraform sur
la même IP. Maintenant, tu sais pourquoi.

### Étape 10 : écrire ton propre user-data (brouillon)

Dans `docs/notes/cloud-config-brouillon.yaml`, écris un user-data qui :

1. crée un utilisateur `admin` avec ta clé SSH publique et `sudo` sans mot de passe ;
2. désactive l'authentification SSH par mot de passe ;
3. met à jour la liste des paquets, puis installe `qemu-guest-agent`, `curl` et `htop` ;
4. **démarre** l'agent QEMU ;
5. règle le fuseau horaire sur `Europe/Paris`.

Tu le testeras pour de vrai au chapitre 6. Demande-moi une revue avant.

### Étape 11 : ménage

Sur Proxmox :

```bash
qm stop 8000 && qm destroy 8000 --purge
```

## Indices (étape 10)

<details><summary>🟢 Indice 1 : une piste</summary>

Modules à chercher dans la doc cloud-init : `users`, `ssh_pwauth`, `package_update`,
`packages`, `runcmd`, `timezone`. Chacun a des exemples en bas de sa page.
</details>

<details><summary>🟡 Indice 2 : les pièges</summary>

- Dans `users`, chaque utilisateur est un élément de liste avec des clés comme `name`,
  `sudo`, `shell`, `ssh_authorized_keys` (une liste), `groups`.
- `sudo` attend une règle sudoers complète : `ALL=(ALL) NOPASSWD:ALL`.
- Si tu définis `users`, l'utilisateur par défaut de l'image (`debian`) n'est plus créé,
  sauf si tu ajoutes l'élément `- default` dans la liste. Pour un serveur, on s'en passe.
- Installer `qemu-guest-agent` ne le démarre pas forcément : c'est le rôle de `runcmd`,
  qui s'exécute **après** l'installation des paquets (étape `final`).
- Pense à `shell: /bin/bash`, sinon l'utilisateur peut avoir `/bin/sh`.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```yaml
#cloud-config
users:
  - name: ___
    groups: [sudo]
    shell: /bin/bash
    sudo: "___"
    ssh_authorized_keys:
      - ___

ssh_pwauth: ___

package_update: ___
packages:
  - ___
  - ___
  - ___

runcmd:
  - [ systemctl, enable, --now, ___ ]

timezone: ___
```
</details>

## Erreurs fréquentes

| Symptôme | Cause probable | Où regarder |
|----------|----------------|-------------|
| `ssh: connect ... Connection refused`, ou pas de réponse | la VM boote encore, ou mauvaise IP ou passerelle | `qm terminal`, puis `qm cloudinit dump <id> network` |
| `Permission denied (publickey)` | mauvais utilisateur ou mauvaise clé | `qm cloudinit dump <id> user` : la bonne clé est-elle là ? |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | nouvelle VM, ou instance-id changé | `ssh-keygen -R <ip>` |
| `cloud-init status` : `error` | erreur dans un module | `/var/log/cloud-init.log` (chercher `WARNING` ou `Traceback`) |
| Le user-data a été modifié, mais rien ne change dans la VM | même instance-id : les modules per-instance ne se relancent pas | c'est normal : recrée la VM ou utilise Ansible |
| Le disque reste à 3 Go | pas de `resize` avant le premier boot | `qm disk resize`, puis reboot (growpart s'exécute à chaque boot) |

## Questions de contrôle

1. Tu modifies le user-data d'une VM existante et tu la redémarres. Que se passe-t-il ? Pourquoi ?
2. Pourquoi le réseau est-il configuré dès `init-local`, avant tout le reste ?
3. Ton `runcmd` n'a pas marché. Quel fichier de log regardes-tu en premier ?
4. Pourquoi cloud-init n'est-il pas le bon outil pour mettre à jour un serveur qui tourne depuis 6 mois ?
5. À quoi sert le CD-ROM `ide2` de la VM ?

<details><summary>Réponses</summary>

1. Sur Proxmox, l'instance-id est une empreinte de la config. Si tu modifies la config
   cloud-init (dans Proxmox), l'instance-id change au reboot : cloud-init rejoue tout,
   comme sur une nouvelle machine, y compris la régénération des clés SSH. Si
   l'instance-id ne change pas, les modules per-instance ne sont pas rejoués et ta
   modification n'est pas appliquée.
2. Parce que les étapes suivantes en ont besoin (installer des paquets, récupérer des clés...).
3. `/var/log/cloud-init-output.log` : il contient la sortie des commandes.
4. Il ne s'exécute qu'à la « naissance » (une fois par instance-id). Le relancer en
   changeant l'instance-id a des effets de bord (clés SSH régénérées). On utilise Ansible
   pour la configuration continue, ou on recrée la VM.
5. C'est la datasource NoCloud : il contient `meta-data`, `user-data` et `network-config`, générés par Proxmox.
</details>
