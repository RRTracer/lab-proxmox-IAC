# Parcours Terraform + cloud-init sur Proxmox

Objectif final : être capable de construire **seul** une infra homelab de prod
(réseaux, templates, VM configurées au premier boot) et de la maintenir dans le temps.

## Comment est construit chaque chapitre

| Section | À quoi elle sert |
|---------|------------------|
| **Ce que tu vas apprendre** | les objectifs, pour savoir où tu vas |
| **Comprendre** | la théorie, expliquée pas à pas, avec des schémas et des exemples |
| **Pas à pas** | l'exercice découpé en petites étapes, avec **ce que tu dois voir** à chaque étape |
| **Indices** | 3 niveaux : 🟢 une piste, 🟡 les noms exacts à utiliser, 🔴 un squelette de code à trous (`___`) |
| **Erreurs fréquentes** | le message d'erreur, ce qu'il veut dire, comment corriger |
| **Questions de contrôle** | pour vérifier que tu as compris, avec les réponses cachées |

Méthode conseillée :

1. Lis **Comprendre** en entier, sans coder.
2. Suis le **Pas à pas**. Après chaque étape, compare avec « tu dois voir ».
3. Bloqué plus de 10 minutes ? Ouvre l'indice 🟢, puis 🟡, puis 🔴. Pas de honte :
   le squelette 🔴 t'oblige quand même à comprendre ce que tu remplis.
4. Réponds aux questions **avant** d'ouvrir les réponses.
5. Demande-moi une **revue** (« revue chapitre 3 ») : je relis ton code, je pose des
   questions, je signale ce qui ne va pas. Je ne réécris pas à ta place, sauf si tu me
   le demandes explicitement.

## Sommaire

| # | Chapitre | Tu sauras... | Durée indicative |
|---|----------|--------------|-----------------|
| 0 | [Préparer son poste de travail](00-preparation.md) | sécuriser le lab, organiser le dépôt | 30 min |
| 1 | [Les bases de Terraform](01-terraform-bases.md) | la syntaxe HCL, provider, init, plan, apply, data sources | 1 h 30 |
| 2 | [Variables, outputs, locals](02-variables.md) | rendre le code paramétrable proprement | 1 h 30 |
| 3 | [Ressources et state](03-ressources-state.md) | le cycle de vie, le state, la dérive, l'import | 1 h 30 |
| 4 | [Comprendre cloud-init](04-cloud-init.md) | comment une VM se configure au premier boot (à la main) | 2 h |
| 5 | [Première VM cloud-init](05-premiere-vm.md) | créer une VM depuis une image cloud avec Terraform | 2 h |
| 6 | [User-data personnalisé](06-user-data.md) | snippets, `templatefile()`, l'agent QEMU | 2 h |
| 7 | [Templates et plusieurs VM](07-templates-for-each.md) | template, clones, `for_each`, `moved` | 2 h |
| 8 | [Le réseau](08-reseau.md) | bridges, NAT, SDN, plan d'adressage | 2 h |
| 9 | [Les modules](09-modules.md) | factoriser, interfaces propres | 1 h 30 |
| 10 | [Vers la prod](10-prod.md) | state distant, secrets, moindre privilège, CI | variable |

## Ta version du provider : bpg/proxmox 0.122

Le provider est **en pleine migration de noms**. Dans ta version, tu trouveras deux
familles : `proxmox_virtual_environment_xxx` (ancienne) et `proxmox_xxx` (nouvelle).
Certaines anciennes ressources sont **dépréciées** : elles marchent encore, mais
Terraform affiche un avertissement et elles disparaîtront.

Ce tutoriel utilise les noms recommandés **pour la 0.122** (vérifiés sur ton lab) :

| Usage | Nom à utiliser | À éviter |
|-------|----------------|----------|
| Version de Proxmox | `data "proxmox_version"` | `proxmox_virtual_environment_version` (déprécié) |
| Liste des nœuds | `data "proxmox_virtual_environment_nodes"` | |
| Télécharger une image | `proxmox_download_file` | `proxmox_virtual_environment_download_file` (déprécié) |
| Une VM | `proxmox_virtual_environment_vm` | `proxmox_vm` (expérimental, va changer) |
| Un snippet cloud-init | `proxmox_virtual_environment_file` | |
| Un bridge | `proxmox_network_linux_bridge` | `proxmox_virtual_environment_network_linux_bridge` (déprécié) |
| SDN | `proxmox_sdn_zone_simple`, `proxmox_sdn_vnet`... | les `proxmox_virtual_environment_sdn_*` (dépréciés) |

Documentation : <https://registry.terraform.io/providers/bpg/proxmox/0.122.0/docs>.
Quand une page de ressource s'ouvre, les sections importantes sont **Example Usage**
(un exemple complet), **Argument Reference** (ce que tu peux écrire) et
**Attribute Reference** (ce que tu peux lire ensuite).

## Rappels sur le lab

- API : `https://192.168.56.20:8006`, nœud `pve`.
- Identifiants : `source ../.proxmox.env` depuis `terraform/` (variables `PROXMOX_VE_*`).
- Réseau `vmbr0` = 192.168.56.0/24 : passerelle `192.168.56.20`, DNS `1.1.1.1`,
  adresses `.1` (ton poste) et `.20` (Proxmox) réservées.
- **Ne touche jamais à `vmbr0` depuis Terraform** : il porte l'API, tu te couperais l'accès.
- En cas de catastrophe : `vagrant snapshot restore clean`.

## Petit lexique

| Terme | Sens |
|-------|------|
| **HCL** | le langage des fichiers `.tf` |
| **Provider** | le plugin qui sait parler à une API (ici celle de Proxmox) |
| **Ressource** | un objet que Terraform crée et gère (VM, fichier, bridge...) |
| **Data source** | un objet que Terraform lit sans le gérer |
| **State** | la mémoire de Terraform : ce qu'il a créé, et avec quel ID |
| **Plan** | la liste des changements que Terraform propose |
| **Image cloud** | un disque d'OS déjà installé, générique, prévu pour cloud-init |
| **Template** | une VM Proxmox figée qu'on clone pour créer des VM |
| **Snippet** | un petit fichier (souvent un user-data) stocké sur Proxmox |
| **User-data** | le fichier de configuration cloud-init : utilisateurs, paquets, commandes |
