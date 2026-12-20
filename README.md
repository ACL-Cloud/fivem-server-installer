# fivem-server-installer

Install a FiveM or RedM server on a Linux server in one command: the recommended FXServer build with txAdmin, run as a systemd service, MariaDB ready for ESX and QBCore (or a RedM recipe), and nightly backups.

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/fivem-server-installer/main/install.sh | sudo bash
```

With your server key from [portal.cfx.re](https://portal.cfx.re) filled in the txAdmin setup:

```bash
curl -fsSL https://raw.githubusercontent.com/ACL-Cloud/fivem-server-installer/main/install.sh | sudo bash -s -- --license-key cfxk_xxxxxxxx --yes
```

[English](README.md) · [Français](README.fr.md)

## What it does

1. Checks the server: Debian or Ubuntu on x86_64 (FXServer has no arm64 build for Linux), RAM, free disk, ports.
2. Reads the Cfx.re build list and downloads the **recommended** FXServer build (or `--channel latest`) into `/opt/fivem/artifacts/<build>`. txAdmin comes inside the build.
3. Installs MariaDB and creates a `fivem` database and a local `fivem` user with a random password. The user may also create databases named `fivem_*`, which is what the txAdmin recipes do.
4. Writes the txAdmin settings to `/etc/fivem/txhost.env` (readable by root only): data folder, ports, the game (`fivem` by default, `redm` with `--game redm`), and the database and server key that the setup wizard fills in for you.
5. Creates a `fivem` system user and a hardened `fivem.service`: starts at boot, restarts after a crash.
6. Opens the game port (TCP and UDP) and the txAdmin port in UFW when it is active.
7. Waits until txAdmin answers, then prints its address and the 4-digit PIN for the first login.

Then open txAdmin in a browser, enter the PIN, link your Cfx.re account and pick a recipe: **ESX Legacy**, **QBCore** or a blank server. The database fields are already filled in. With `--game redm`, the wizard only offers RedM recipes instead.

## Daily use

```bash
sudo fx-ctl status          # service, build, txAdmin, database, last backup
sudo fx-ctl pin             # the txAdmin PIN, until the first admin account exists
sudo fx-ctl logs
sudo fx-ctl restart         # also: start, stop
sudo fx-ctl backup
sudo fx-ctl update          # newest recommended build; --channel latest for the newest one
sudo fx-ctl uninstall       # keeps files, database and backups; --purge deletes the server and its databases
```

Starting and stopping the game server itself, resources, players and scheduled restarts are done in txAdmin. `fx-ctl` handles what is around it: the service, the build, the database and the backups.

## Updates

`fx-ctl update` makes a backup, downloads the new build next to the old one, switches the `/opt/fivem/server` link and restarts. The build before is kept, so going back is:

```bash
sudo ln -sfn /opt/fivem/artifacts/<old build> /opt/fivem/server && sudo systemctl restart fivem
```

Cfx.re marks one build as recommended; newer builds can break resources. Stay on recommended unless a resource needs a newer one.

## Backups

Every night at about 04:45 (systemd timer `fivem-backup.timer`), 7 kept by default (`--keep N`), in `/var/backups/fivem/`. An archive holds `txData` (server.cfg, resources, txAdmin admins and settings) and a dump of every `fivem` and `fivem_*` database, made with `--single-transaction` so players can stay online. The FXServer build is not in it, the installer downloads it again.

Copy the backups off the server: a backup on the same disk does not survive the disk.

## Options

| Option | Default | |
|---|---|---|
| `--game NAME` | `fivem` | `fivem` or `redm`: the txAdmin setup only offers recipes for that game |
| `--channel NAME` | `recommended` | `recommended` or `latest` FXServer build |
| `--port N` | `30120` | Game port, TCP and UDP |
| `--txadmin-port N` | `40120` | txAdmin web panel |
| `--license-key KEY` | asked in txAdmin | Server key `cfxk_...` from [portal.cfx.re](https://portal.cfx.re) |
| `--max-slots N` | | Highest player count txAdmin accepts in `server.cfg` |
| `--no-db` | | No MariaDB (only for servers without ESX or QBCore) |
| `--keep N` | `7` | Nightly backups kept |
| `-y`, `--yes` | | No questions |

Run the installer again with other options to change an existing server; files and database stay.

## Requirements

- Debian 12 or 13, Ubuntu 22.04, 24.04 or 26.04, with systemd, on x86_64
- 4 GB of RAM or more for ESX or QBCore (2 GB for a small blank server), 4 GB of free disk
- Root access
- A free server key from [portal.cfx.re](https://portal.cfx.re)

## Files

| Path | |
|---|---|
| `/opt/fivem/txData` | txAdmin data: `server.cfg`, resources, admins, logs |
| `/opt/fivem/artifacts` | FXServer builds (the current one and the one before) |
| `/opt/fivem/server` | Link to the build in use |
| `/opt/fivem/installer.conf` | What is installed (channel, build, ports) |
| `/etc/fivem/txhost.env` | txAdmin settings and database password (root only) |
| `/var/backups/fivem` | Backups |
| `/var/log/fivem-server-installer.log` | Install log |

## FAQ

**I lost the PIN.** `sudo fx-ctl pin`. If it says nothing, `sudo fx-ctl restart` and run it again: txAdmin prints a new PIN at each start until an admin account exists.

**Where is the database password?** In `/etc/fivem/txhost.env` (`TXHOST_DEFAULT_DBPASS`), readable by root. The database only listens on the machine itself.

**RedM?** Yes: pass `--game redm` when you install. It writes `TXHOST_GAME_NAME=redm` in `/etc/fivem/txhost.env`, so the txAdmin setup only offers RedM recipes (the basic RedM server, or a framework recipe such as VORP), and those recipes write `set gamename rdr3` in `server.cfg`. Everything else is the same: same artifacts, systemd service, MariaDB, backups and `fx-ctl`. Pick the game before you deploy a recipe in txAdmin: changing `--game` afterwards does not convert a server that is already deployed.

**Several servers on one machine?** Not with this script: it manages one server in `/opt/fivem`. txAdmin can run more than one profile, but each needs its own ports and resources.

**Can I use my own MariaDB or MySQL?** Pass `--no-db` and fill in your own database in the txAdmin setup.

## Tests

```bash
bash -n install.sh && shellcheck install.sh
```

Each release is run on a fresh Debian 13 VM: install with `curl | bash`, txAdmin answering, PIN, `fx-ctl` status, backup, update, uninstall.

## Contributing

Issues and pull requests are welcome. Keep it a single file, keep `shellcheck` clean, and test on a fresh VM. Ideas are discussed in [Discussions](https://github.com/ACL-Cloud/fivem-server-installer/discussions).

## Related

- [game-server-docker-compose](https://github.com/ACL-Cloud/game-server-docker-compose): Docker Compose files for 10 dedicated game servers
- [minecraft-server-installer](https://github.com/ACL-Cloud/minecraft-server-installer): the same idea for Minecraft Java

## Hosting

Rather not manage a server? This installer is tested on [ACLClouds](https://aclclouds.com/en/games/fivem?utm_source=github&utm_campaign=fivem-server-installer), which also offers managed FiveM hosting with txAdmin ready to use.

## License

MIT, (c) ACLClouds. Not affiliated with Cfx.re, Rockstar Games or Take-Two Interactive. FiveM and txAdmin are developed by Cfx.re; running a server means accepting the [FiveM terms](https://fivem.net/terms) and the [Cfx.re platform license](https://fivem.net/terms).
