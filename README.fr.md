# fivem-server-installer

Installer un serveur FiveM ou RedM sur un serveur Linux en une commande : la version FXServer recommandée avec txAdmin, lancée en service systemd, MariaDB prête pour ESX et QBCore (ou une recette RedM), et des sauvegardes chaque nuit.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/fivem-server-installer/main/install.sh | sudo bash
```

Avec votre clé serveur de [portal.cfx.re](https://portal.cfx.re) déjà remplie dans l'assistant txAdmin :

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/fivem-server-installer/main/install.sh | sudo bash -s -- --license-key cfxk_xxxxxxxx --yes
```

[English](README.md) · [Français](README.fr.md)

## Ce que fait le script

1. Vérifie le serveur : Debian ou Ubuntu en x86_64 (FXServer n'existe pas en arm64 sous Linux), mémoire, disque libre, ports.
2. Lit la liste des versions Cfx.re et télécharge la version FXServer **recommandée** (ou `--channel latest`) dans `/opt/fivem/artifacts/<version>`. txAdmin est inclus dedans.
3. Installe MariaDB et crée une base `fivem` et un utilisateur local `fivem` avec un mot de passe aléatoire. Cet utilisateur peut aussi créer des bases `fivem_*`, ce que font les recettes txAdmin.
4. Écrit les réglages txAdmin dans `/etc/fivem/txhost.env` (lisible par root seulement) : dossier de données, ports, jeu (`fivem` par défaut, `redm` avec `--game redm`), base et clé serveur que l'assistant remplit pour vous.
5. Crée un utilisateur système `fivem` et un service `fivem.service` durci : démarre avec la machine, redémarre après un plantage.
6. Ouvre le port du jeu (TCP et UDP) et celui de txAdmin dans UFW s'il est actif.
7. Attend que txAdmin réponde, puis affiche son adresse et le code PIN à 4 chiffres de la première connexion.

Ouvrez ensuite txAdmin dans un navigateur, entrez le PIN, liez votre compte Cfx.re et choisissez une recette : **ESX Legacy**, **QBCore** ou un serveur vide. Les champs de la base sont déjà remplis. Avec `--game redm`, l'assistant ne propose que des recettes RedM.

## Au quotidien

```bash
sudo fx-ctl status          # service, version, txAdmin, base, dernière sauvegarde
sudo fx-ctl pin             # le PIN txAdmin, tant qu'aucun compte admin n'existe
sudo fx-ctl logs
sudo fx-ctl restart         # aussi : start, stop
sudo fx-ctl backup
sudo fx-ctl update          # dernière version recommandée ; --channel latest pour la toute dernière
sudo fx-ctl uninstall       # garde fichiers, base et sauvegardes ; --purge supprime le serveur et ses bases
```

Le démarrage du serveur de jeu lui-même, les ressources, les joueurs et les redémarrages planifiés se gèrent dans txAdmin. `fx-ctl` s'occupe de ce qui l'entoure : le service, la version, la base et les sauvegardes.

## Mises à jour

`fx-ctl update` fait une sauvegarde, télécharge la nouvelle version à côté de l'ancienne, change le lien `/opt/fivem/server` et redémarre. La version précédente est gardée, donc revenir en arrière se fait ainsi :

```bash
sudo ln -sfn /opt/fivem/artifacts/<ancienne version> /opt/fivem/server && sudo systemctl restart fivem
```

Cfx.re marque une version comme recommandée ; les plus récentes peuvent casser des ressources. Restez sur la recommandée sauf si une ressource en demande une plus récente.

## Sauvegardes

Chaque nuit vers 04:45 (minuteur systemd `fivem-backup.timer`), 7 gardées par défaut (`--keep N`), dans `/var/backups/fivem/`. Une archive contient `txData` (server.cfg, ressources, admins et réglages txAdmin) et un export de toutes les bases `fivem` et `fivem_*`, fait avec `--single-transaction` pour que les joueurs puissent rester connectés. La version FXServer n'y est pas, le script la retélécharge.

Copiez les sauvegardes hors du serveur : une sauvegarde sur le même disque ne survit pas au disque.

## Options

| Option | Par défaut | |
|---|---|---|
| `--game NOM` | `fivem` | `fivem` ou `redm` : l'assistant txAdmin ne propose que les recettes de ce jeu |
| `--channel NOM` | `recommended` | Version FXServer `recommended` ou `latest` |
| `--port N` | `30120` | Port du jeu, TCP et UDP |
| `--txadmin-port N` | `40120` | Panneau web txAdmin |
| `--license-key CLÉ` | demandée dans txAdmin | Clé serveur `cfxk_...` de [portal.cfx.re](https://portal.cfx.re) |
| `--max-slots N` | | Nombre de joueurs maximum accepté par txAdmin dans `server.cfg` |
| `--no-db` | | Pas de MariaDB (seulement pour un serveur sans ESX ni QBCore) |
| `--keep N` | `7` | Sauvegardes de nuit gardées |
| `-y`, `--yes` | | Aucune question |

Relancez le script avec d'autres options pour modifier un serveur existant ; fichiers et base restent.

## Prérequis

- Debian 12 ou 13, Ubuntu 22.04, 24.04 ou 26.04, avec systemd, en x86_64
- 4 Go de mémoire ou plus pour ESX ou QBCore (2 Go pour un petit serveur vide), 4 Go de disque libre
- Accès root
- Une clé serveur gratuite de [portal.cfx.re](https://portal.cfx.re)

## Fichiers

| Chemin | |
|---|---|
| `/opt/fivem/txData` | Données txAdmin : `server.cfg`, ressources, admins, journaux |
| `/opt/fivem/artifacts` | Versions FXServer (l'actuelle et la précédente) |
| `/opt/fivem/server` | Lien vers la version utilisée |
| `/opt/fivem/installer.conf` | Ce qui est installé (canal, version, ports) |
| `/etc/fivem/txhost.env` | Réglages txAdmin et mot de passe de la base (root seulement) |
| `/var/backups/fivem` | Sauvegardes |
| `/var/log/fivem-server-installer.log` | Journal d'installation |

## FAQ

**J'ai perdu le PIN.** `sudo fx-ctl pin`. S'il ne trouve rien, `sudo fx-ctl restart` puis relancez-le : txAdmin affiche un nouveau PIN à chaque démarrage tant qu'aucun compte admin n'existe.

**Où est le mot de passe de la base ?** Dans `/etc/fivem/txhost.env` (`TXHOST_DEFAULT_DBPASS`), lisible par root. La base n'écoute que sur la machine elle-même.

**RedM ?** Oui : passez `--game redm` à l'installation. Cela écrit `TXHOST_GAME_NAME=redm` dans `/etc/fivem/txhost.env`, donc l'assistant txAdmin ne propose que des recettes RedM (le serveur RedM de base, ou une recette de framework comme VORP), et ces recettes écrivent `set gamename rdr3` dans `server.cfg`. Tout le reste est inchangé : mêmes fichiers, service systemd, MariaDB, sauvegardes et `fx-ctl`. Choisissez le jeu avant de déployer une recette dans txAdmin : changer `--game` ensuite ne convertit pas un serveur déjà déployé.

**Plusieurs serveurs sur une machine ?** Pas avec ce script : il gère un seul serveur dans `/opt/fivem`.

**Puis-je utiliser ma propre MariaDB ou MySQL ?** Passez `--no-db` et indiquez votre base dans l'assistant txAdmin.

## Tests

```bash
bash -n install.sh && shellcheck install.sh
```

Chaque version est testée sur une VM Debian 13 neuve : installation avec `curl | bash`, réponse de txAdmin, PIN, `fx-ctl` status, sauvegarde, mise à jour, désinstallation.

## Contribuer

Issues et pull requests bienvenues. Un seul fichier, `shellcheck` propre, test sur une VM neuve. Les idées se discutent dans les [Discussions](https://github.com/ACL-Cloud/fivem-server-installer/discussions).

## Projets liés

- [game-server-docker-compose](https://github.com/ACL-Cloud/game-server-docker-compose) : fichiers Docker Compose pour 10 serveurs de jeu dédiés
- [minecraft-server-installer](https://github.com/ACL-Cloud/minecraft-server-installer) : la même idée pour Minecraft Java

## Héberger

Vous préférez ne pas gérer de serveur ? Ce script est testé sur [ACLClouds](https://aclclouds.com/fr/games/fivem?utm_source=github&utm_campaign=fivem-server-installer), qui propose aussi un hébergement FiveM géré avec txAdmin prêt à l'emploi.

## Licence

MIT, (c) ACLClouds. Sans lien avec Cfx.re, Rockstar Games ni Take-Two Interactive. FiveM et txAdmin sont développés par Cfx.re ; faire tourner un serveur implique d'accepter les [conditions FiveM](https://fivem.net/terms).
