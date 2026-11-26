# 8. Le réseau

> ⚠️ Avant ce chapitre : `vagrant snapshot save avant-reseau`. Une erreur réseau sur le
> nœud peut te couper de l'API. Et rappel : **ne jamais toucher à `vmbr0`**.

## Ce que tu vas apprendre

- Écrire un plan d'adressage avant d'écrire du code.
- Créer un réseau isolé avec un **bridge Linux**.
- Créer un réseau avec accès Internet grâce au **SDN** de Proxmox (et son SNAT).
- Donner plusieurs cartes réseau à une VM, avec cloud-init.
- Joindre une VM qui n'est pas directement accessible : le **rebond SSH** (bastion).

## Comprendre

### 1. Le réseau dans Proxmox

Une VM se branche sur un **bridge** : un switch virtuel dans le nœud.

```text
                       ┌──────────────── nœud Proxmox ─────────────────┐
 ton poste ── vboxnet0 ─┤ vmbr0 (192.168.56.20)   ← management + API    │
 192.168.56.1           │   ├── VM web (.101)                           │
                        │                                               │
                        │ vmbr1 (10.10.10.1)      ← bridge sans port :  │
                        │   ├── VM web (2e carte)    réseau interne     │
                        │   └── VM db                                   │
                        │                                               │
                        │ vnetapp (10.20.0.1)     ← vnet SDN avec SNAT  │
                        │   └── VM app  ──NAT──► eth0 ──► Internet      │
                        └───────────────────────────────────────────────┘
```

- Un bridge **avec port physique** (`vmbr0` est relié à `eth1`) prolonge un vrai réseau :
  tes VM sont joignables depuis ton poste.
- Un bridge **sans port** (`vmbr1`) est un switch isolé : seules les VM branchées dessus
  (et le nœud, s'il a une IP sur ce bridge) se voient.

### 2. Deux façons de créer des réseaux

| | Bridges Linux | SDN (Software Defined Network) |
|---|---|---|
| Portée | un nœud | tout le cluster |
| Ressources (0.122) | `proxmox_network_linux_bridge` | `proxmox_sdn_zone_simple`, `proxmox_sdn_vnet`, `proxmox_sdn_subnet`, `proxmox_sdn_applier` |
| Accès Internet (NAT) | ❌ à faire à la main (iptables) | ✅ `snat = true` sur le subnet |
| DHCP intégré | ❌ | ✅ (avec dnsmasq) |
| Application | immédiate | il faut **appliquer** la configuration (applier) |

Le SDN est la direction que prend Proxmox. Pour un homelab à un nœud, les deux se valent ;
le SDN a l'avantage du NAT et du DHCP intégrés.

### 3. Le SDN en 4 objets

```text
zone (simple)  →  vnet (= un bridge)  →  subnet (CIDR, passerelle, SNAT)  →  applier
"lab"             "vnetapp"              10.20.0.0/24, gw .1, snat            « applique ! »
```

- **zone** : le type de réseau (`simple` = local au nœud, sans VLAN).
- **vnet** : le réseau sur lequel on branche les VM. Son `id` devient le nom du bridge
  (`bridge = "vnetapp"` dans la VM). ⚠️ **8 caractères maximum**, lettres et chiffres.
- **subnet** : l'adressage. Avec `gateway`, le nœud prend cette IP sur le vnet ; avec
  `snat = true`, Proxmox crée tout seul la règle NAT vers Internet.
- **applier** : la configuration SDN est d'abord « en attente » (comme le bouton Apply de
  l'interface). `proxmox_sdn_applier` l'applique. Il doit dépendre des 3 autres
  (`depends_on`), sinon il risque de s'exécuter avant eux.

### 4. ⚠️ Le piège du destroy SDN

Lors d'un `terraform destroy`, l'applier est détruit **en premier** (c'est l'inverse des
dépendances), puis les zone, vnet et subnet sont supprimés... mais **la suppression n'est
plus appliquée**. Résultat : le vnet existe encore sur le nœud.

Après un destroy SDN, applique manuellement :
- interface web : Datacenter → SDN → **Apply** ;
- ou en ligne de commande : `ssh root@192.168.56.20 pvesh set /cluster/sdn`.

Vérifie avec `ip -br a` sur le nœud. *(Constaté sur ce lab avec le provider 0.122.)*

### 5. Plusieurs cartes réseau et cloud-init

Chaque `network_device` crée une carte (`eth0`, `eth1`...). Dans `initialization`, chaque
bloc `ip_config` configure une carte, **dans le même ordre** :

```hcl
network_device { bridge = "vmbr0" }      # eth0
network_device { bridge = "vmbr1" }      # eth1

initialization {
  ip_config {                            # → eth0
    ipv4 { address = "...", gateway = "..." }
  }
  ip_config {                            # → eth1
    ipv4 { address = "..." }             # pas de gateway : une seule route par défaut !
  }
}
```

**Une seule passerelle par VM** : celle de la carte qui doit sortir sur Internet. Deux
passerelles = deux routes par défaut = comportement imprévisible.

### 6. Le rebond SSH

Ton poste ne connaît que `192.168.56.0/24`. Une VM uniquement sur `10.20.0.0/24` n'est pas
joignable directement. Mais le nœud Proxmox, lui, est sur les deux réseaux : on « rebondit » dessus.

```bash
ssh -J root@192.168.56.20 admin@10.20.0.10
```

C'est le principe du **bastion**, très courant en prod.

## Pas à pas

### Étape 1 : le plan d'adressage

Crée `docs/notes/adressage.md` et remplis-le **avant** tout code :

```text
Réseau        Type      CIDR             Passerelle       Internet ?   Usage
mgmt          vmbr0     192.168.56.0/24  .20 (pve)        oui (NAT)    admin, accès depuis le poste
interne       vmbr1     10.10.10.0/24    aucune           non          trafic entre VM (ex. web → db)
app           SDN       10.20.0.0/24     .1 (pve)         oui (SNAT)   VM applicatives
```

Puis, dans `terraform.tfvars`, ajoute une variable (une map d'objets) décrivant ces réseaux.
Ton code utilisera ces valeurs, jamais des IP en dur.

### Étape 2 : un bridge isolé

Crée `vmbr1` avec `proxmox_network_linux_bridge` : nœud, nom, `address` = l'IP du nœud sur ce
réseau (`10.10.10.1/24`), un commentaire. **Pas de `ports`** (bridge isolé).

`terraform apply`, puis sur le nœud : `ip -br a | grep vmbr`.

**Tu dois voir :** `vmbr1 ... 10.10.10.1/24` (état `UNKNOWN` ou `DOWN` tant qu'aucune VM
n'est branchée : c'est normal). Et `vmbr0` n'a pas bougé.

### Étape 3 : une 2e carte sur `web`

Ajoute à ta VM `web` une 2e carte sur `vmbr1`, avec l'IP `10.10.10.101/24` **sans passerelle**.
Fais pareil pour `monitoring` (`10.10.10.103`).

Lis bien le plan : modification sur place ou remplacement ? Applique.

Puis :

```bash
ssh admin@192.168.56.101
ip -br a                    # eth0 et eth1 avec les bonnes IP
ping -c1 10.10.10.103       # monitoring via le réseau interne
ping -c1 10.10.10.1         # le nœud
ip route                    # une seule route "default", via eth0
```

**Tu dois voir :** les deux pings répondent, et une seule route par défaut.

> 💡 Si `eth1` n'a pas d'IP : ajouter un `ip_config` change la config cloud-init, mais
> c'est `network-config` qui est relu. Si besoin, recrée la VM (`-replace`) : c'est
> l'approche immuable.

### Étape 4 : un réseau SDN avec Internet

Crée les 4 objets SDN :
- zone simple `lab`, sur le nœud `pve` ;
- vnet `vnetapp` dans cette zone ;
- subnet `10.20.0.0/24`, passerelle `10.20.0.1`, `snat = true` ;
- un applier qui dépend des trois.

`terraform apply`, puis sur le nœud :

```bash
ip -br a | grep vnetapp
iptables -t nat -S POSTROUTING | grep 10.20
```

**Tu dois voir :** `vnetapp ... 10.20.0.1/24`, et une règle `SNAT` pour `10.20.0.0/24`
créée automatiquement par Proxmox.

### Étape 5 : une VM uniquement sur le SDN

Ajoute une VM `app` (via ta map `vms`, avec `for_each`, donc sans dupliquer de code)
dont l'unique carte est sur `vnetapp`, avec l'IP `10.20.0.10/24` et la passerelle `10.20.0.1`.

> Ta ressource VM utilise sans doute `vmbr0` et `var.lab_network` en dur. C'est le moment
> d'ajouter à l'objet de chaque VM un champ réseau (`network = optional(string, "mgmt")`)
> et d'aller chercher bridge, CIDR et passerelle dans ta map de réseaux de l'étape 1.

Puis, depuis ton poste :

```bash
ssh -J root@192.168.56.20 admin@10.20.0.10
ping -c1 1.1.1.1        # dans la VM : Internet via le SNAT du SDN
```

**Tu dois voir :** la connexion par rebond fonctionne, et le ping sort sur Internet.

### Étape 6 : détruire proprement

Détruis la VM `app` et le SDN (retire-les du code ou utilise `-target`). Puis, sur le nœud :
`ip -br a | grep vnetapp`. Que constates-tu ? Relis la section 4, applique la correction,
et vérifie.

## Indices

<details><summary>🟢 Indice 1 : une piste</summary>

- Les ressources SDN sont listées dans la doc à la rubrique « SDN » ; regarde l'exemple
  complet sur la page de `proxmox_sdn_applier`.
- Pour la VM sur `vnetapp` : le `bridge` d'un `network_device` est simplement l'`id` du vnet.
- Pour sélectionner le bon réseau d'une VM : `var.networks[each.value.network].bridge`.
</details>

<details><summary>🟡 Indice 2 : les éléments exacts</summary>

- Bridge : `name = "vmbr1"`, `address = "10.10.10.1/24"`, `node_name`, `comment`.
- Zone : `id = "lab"`, `nodes = [var.node_name]`.
- Vnet : `id = "vnetapp"`, `zone = proxmox_sdn_zone_simple.lab.id`.
- Subnet : `vnet = proxmox_sdn_vnet.app.id`, `cidr`, `gateway`, `snat = true`.
- Applier : `depends_on = [proxmox_sdn_zone_simple.lab, proxmox_sdn_vnet.app, proxmox_sdn_subnet.app]`.
- 2e carte sans passerelle : un `ip_config { ipv4 { address = "..." } }` sans `gateway`.
</details>

<details><summary>🔴 Indice 3 : squelette à trous</summary>

```hcl
resource "proxmox_network_linux_bridge" "interne" {
  node_name = var.node_name
  name      = "___"
  address   = "___"
  comment   = "Réseau interne entre VM (géré par Terraform)"
}

resource "proxmox_sdn_zone_simple" "lab" {
  id    = "___"
  nodes = [___]
}

resource "proxmox_sdn_vnet" "app" {
  id   = "___"          # 8 caractères max
  zone = ___
}

resource "proxmox_sdn_subnet" "app" {
  vnet    = ___
  cidr    = "___"
  gateway = "___"
  snat    = ___
}

resource "proxmox_sdn_applier" "this" {
  depends_on = [___, ___, ___]
}
```

```hcl
# Dans la VM, pour 2 cartes :
network_device { bridge = "vmbr0" }
network_device { bridge = ___ }

initialization {
  # ...
  ip_config {
    ipv4 {
      address = "___"
      gateway = "___"
    }
  }
  ip_config {
    ipv4 {
      address = "___"
    }
  }
}
```
</details>

## Pour aller plus loin

- **Appliquer les modifications SDN** : l'applier n'agit qu'à sa création. Si tu modifies
  le subnet plus tard, rien n'est appliqué. Cherche dans la doc Terraform l'argument de
  `lifecycle` nommé `replace_triggered_by` : il permet de recréer l'applier (donc de
  réappliquer) quand une autre ressource change. Teste-le et vérifie sur le nœud.
- **DHCP SDN** : zone avec `dhcp = "dnsmasq"` et `ipam = "pve"`, subnet avec `dhcp_range`.
  Il faut d'abord installer dnsmasq sur le nœud (`apt install dnsmasq`, puis désactiver
  le service global : `systemctl disable --now dnsmasq`). Demande-moi si tu bloques.
- **VLAN** : un bridge avec `vlan_aware = true`, et `vlan_id` dans le `network_device` de la VM.

## Erreurs fréquentes

| Message ou symptôme | Cause | Solution |
|---------------------|-------|----------|
| API injoignable après un apply réseau | tu as touché `vmbr0` (ou à l'interface qui le porte) | `vagrant snapshot restore avant-reseau` |
| `id` du vnet refusé | plus de 8 caractères, ou caractères spéciaux | nom court : `vnetapp` |
| vnet absent de `ip -br a` après l'apply | applier absent, ou exécuté avant les autres | `depends_on` sur l'applier ; ou Apply dans l'interface |
| vnet encore présent après destroy | piège de la section 4 | `pvesh set /cluster/sdn` |
| VM avec 2 cartes : Internet coupé ou aléatoire | passerelle sur les deux `ip_config` | une seule passerelle |
| `ssh -J` : `Permission denied` sur le rebond | ta clé n'est pas sur root@pve | vérifie avec `ssh root@192.168.56.20` |
| Un bridge créé n'apparaît pas dans Terraform ou l'interface | droits `SDN.Audit` manquants (pas dans le lab : jeton Administrator) | à garder en tête pour le jeton restreint du chapitre 10 |

## Questions de contrôle

1. Pourquoi ne faut-il jamais gérer `vmbr0` avec Terraform dans ce lab ?
2. Différence entre un bridge avec port physique et un bridge sans port ?
3. Pourquoi une VM sur `vmbr1` n'a-t-elle pas Internet, alors qu'une VM sur `vnetapp` l'a ?
4. Pourquoi une seule passerelle par VM ?
5. Qu'apporterait le SDN par rapport aux bridges sur un cluster de 3 nœuds ?

<details><summary>Réponses</summary>

1. C'est l'interface qui porte l'IP de management et l'API : une erreur, et Terraform
   (comme toi) perd l'accès au nœud.
2. Avec port physique, le bridge est relié à un réseau réel (les VM sont joignables de
   l'extérieur). Sans port, c'est un switch interne isolé.
3. Il n'y a pas de règle NAT pour `10.10.10.0/24` (le provider ne gère pas iptables). Pour
   `vnetapp`, `snat = true` demande à Proxmox de créer la règle.
4. Deux passerelles créent deux routes par défaut : le noyau en choisit une, le trafic
   peut partir par le mauvais réseau.
5. Une définition unique pour tout le cluster (pas de bridge à recréer à la main sur
   chaque nœud), des zones VLAN/VXLAN pour relier les nœuds, et l'IPAM/DHCP centralisés.
</details>
