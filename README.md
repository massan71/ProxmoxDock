# ProxmoxDock

A macOS Dock and menu bar app to monitor and manage a [Proxmox VE](https://www.proxmox.com/en/proxmox-virtual-environment) server or cluster through its [REST API](https://pve.proxmox.com/wiki/Proxmox_VE_API).

> Independent project, not affiliated with or endorsed by Proxmox Server Solutions GmbH.

## Features

- **Dock icon badge** with the number of problems: offline nodes, lost quorum, failed tasks in the last 24 hours, storage above a threshold (90% by default) or unavailable, unhealthy ZFS pools, disks failing SMART, HA errors, Ceph warnings and guests without a recent backup or not in any backup job; `!` when the connection fails
- **Dismiss problems** you've seen (one, several or all, from the Overview, the Tasks list or the menu bar): they leave the badge until they go away, and count again if they come back; dismissed problems can be restored
- **Dock menu** and optional **menu bar icon** with node status, running guests, problems and tasks in progress; the Dock icon can be hidden to use the app only from the menu bar
- **Overview**: nodes online, running VMs/containers, problems, failed tasks, Ceph health, and per node CPU, memory, root disk, ZFS pools, SMART summary and available updates
- **Fix problems**: each problem has a one-line advice and a **Fix** menu: show the log of a failed task and back the guest up again or start it, back up a guest that has no recent backup, reboot a node that needs a new kernel (with confirmation, listing its running guests), upgrade, and for storage, ZFS, disks, HA, Ceph and quorum open the node shell with the diagnostic command (`zpool status -v`, `smartctl -a`, `pvesm status`, `ha-manager status`, `ceph health detail`, `pvecm status`) copied, ready to paste. Task logs can also be opened from the Tasks list
- **Updates**: the packages waiting to be installed on each node (current → new version, origin, Proxmox and kernel packages marked), with a badge in the sidebar, a notification when new ones appear, and a warning when a node runs an older kernel than the newest installed one and needs a reboot. **Refresh Package List** runs `apt update` on the node; **Upgrade…** opens the node shell running the Proxmox upgrade, as the Upgrade button of the web interface does — you review and confirm it there (Proxmox allows it only to `root@pam`)
- **VMs & Containers**: status, ID, name and tags, **IP addresses**, type, node, CPU, memory, uptime and **last backup**, with search (also by IP) and filters; right-click to **start, shut down, reboot or stop** a guest, **copy its IP, SSH to it** in Terminal or **open it in the browser**
- **Guest details** (double-click): power actions, **snapshots** (take, with or without RAM; roll back, optionally starting the guest; delete), **backups** (list with date, storage, size, notes and PBS verification; protect, unprotect or delete) and **back up now** (vzdump with zstd to a storage of your choice, snapshot/suspend/stop mode)
- **Performance charts** in their own windows: CPU, IO wait, load, memory and network for nodes; CPU, memory, network and disk I/O for VMs and containers — last hour, day, week, month or year, refreshed every minute, from Proxmox's own history (RRD)
- **Consoles**: open a node's shell (xterm.js) or a VM (noVNC) or container (xterm.js) console in its own window — from the terminal button on a node, a guest's context menu or the guest details
- **Community Scripts**: browse the [community-scripts.org](https://community-scripts.org) Proxmox VE Helper-Scripts (apps as containers or VMs, host tools, add-ons) with search, categories and a **New** tab (scripts added in the last 30 days, newest first); **Install** (after a confirmation) opens the node's shell and starts the official one-line command there as soon as the shell prompt appears, and you answer the installer in that window. **Manual** copies the command instead
- **New VM / New Container**: create a VM (ISO, Linux or Windows, UEFI, TPM for Windows 11, guest agent) or an LXC container (template, root password or SSH key, unprivileged, nesting, DHCP or static IP) with the essentials: node, next free ID, CPU, memory, disk storage and size, network bridge, start after creation and at boot. Container templates can be downloaded from the same window
- **Storage**: usage of every storage, shared storage listed once
- **Tasks**: tasks of the last 24 hours, with failed ones highlighted; tasks started from the app show their progress until they finish
- Notifications for failed tasks, nodes going offline and new health problems
- Automatic refresh (1–30 min, and right after the Mac wakes up or the network comes back); optional open at login
- Every action that changes something asks for confirmation first

## Install

With [Homebrew](https://brew.sh):

```bash
brew install --cask massan71/tap/proxmoxdock
```

Update with `brew upgrade --cask proxmoxdock`. Or download the zip from [Releases](https://github.com/massan71/ProxmoxDock/releases/latest) and move `ProxmoxDock.app` to `/Applications`.

The app is ad-hoc signed and not notarized. The Homebrew cask removes the quarantine flag so it opens directly; with the zip, macOS blocks the first launch until you click **Open Anyway** in System Settings → Privacy & Security.

Requires macOS 14 or later (universal: Apple silicon and Intel) and Proxmox VE with API tokens (6.2 or later).

## Setup

1. In the Proxmox web interface: **Datacenter → Permissions → API Tokens → Add**. Note the token ID (e.g. `root@pam!proxmoxdock`) and the secret, which is shown only once.
2. With *Privilege Separation* on (the default), give the token permissions under **Permissions → Add → API Token Permission**:
   - viewing: **PVEAuditor** on `/`
   - creating VMs and containers: **VM.Allocate** on `/vms` (or a pool), **Datastore.AllocateSpace** on the disk storage, **SDN.Use** on the bridge, plus **Datastore.AllocateTemplate** to download container templates (privileged containers also need **Sys.Modify** on `/`) — for example the **PVEVMAdmin** role on `/vms`, **PVEDatastoreUser** on the storage and **PVESDNUser** on `/sdn/zones/localnetwork`
   - power actions: **VM.PowerMgmt**; snapshots: **VM.Snapshot** (and **VM.Snapshot.Rollback**; since Proxmox VE 9.3, rolling back a container and starting it also needs **VM.PowerMgmt**); backups: **VM.Backup** plus **Datastore.AllocateSpace** on the backup storage — for example the **PVEVMAdmin** role on `/vms` and **PVEDatastoreUser** on the backup storage
3. In ProxmoxDock open **Settings** (⌘,), enter the server URL (port 8006 is added if missing), token ID and secret, then click **Save and Test**.
4. Allow ProxmoxDock to access the local network when macOS asks.

### Guest IP addresses

VMs report their addresses through the **QEMU guest agent**: install `qemu-guest-agent` in the VM and enable *QEMU Guest Agent* under the VM's Options; the token needs **VM.GuestAgent.Audit** (**VM.Monitor** before Proxmox VE 9). Containers report their interfaces directly (**VM.Audit**). Loopback, link-local and container-runtime bridge addresses (Docker, Podman, Kubernetes) are left out, IPv4 first. Addresses refresh every 5 minutes and when you open a guest's details. "SSH to…" opens Terminal with the user name set in Settings (`root` by default).

### Backups

Every 30 minutes (and when you open a guest) ProxmoxDock lists the backups on every storage that holds them. A guest is reported when it isn't in any backup job (from Proxmox's own `not-backed-up` check) or when its newest backup is older than a threshold (7 days by default) — or it has never been backed up. Templates and guests tagged `nobackup` are skipped; the threshold, the job check and the tag are in **Settings → Backups**. Listing needs **Datastore.Audit** and the job check **Sys.Audit** (both in PVEAuditor); protecting a backup needs write access to the storage, deleting one **Datastore.Allocate** (or **VM.Backup** plus **Datastore.AllocateSpace**). Restoring is left to the Proxmox web interface.

### Community Scripts

The catalog comes from community-scripts.org's public metadata API (`db.community-scripts.org`, the same source as the official ProxmoxVE-Local app), refreshed once a day; the scripts themselves are in [community-scripts/ProxmoxVE](https://github.com/community-scripts/ProxmoxVE). Only scripts that run from a Proxmox VE node shell are listed (no deleted, disabled or in-development scripts, no add-ons meant to run inside a container or VM, no tools for other Proxmox products). ProxmoxDock runs a script only when you click **Install** and confirm: it checks that the script file exists, shows the exact command with a link to its source, opens the node shell and types the command there once the prompt appears (it's also copied, so you can paste it yourself if the prompt isn't recognized within a minute). You answer the installer's prompts in that window. The commands run as root on the host, so read the source first, as with any installer. The console login rules above apply. This project is not affiliated with community-scripts.

### Performance charts

Open them from the chart button on a node card, a guest's context menu (**Show Performance**) or the **Performance** button in the guest details. They use the history Proxmox already keeps (the same data as its web charts), so nothing needs to be installed; nodes need **Sys.Audit**, guests **VM.Audit** (both in PVEAuditor).

### Health checks

On every refresh ProxmoxDock checks storage availability, ZFS pool health (`zpool` state other than ONLINE), HA resources in error and, when the cluster uses Ceph storage, Ceph health. Every hour it also checks the disks' SMART status and the list of available updates; both can be turned off in **Settings → Health Checks** (Proxmox queries every disk for SMART, which can wake hard disks from standby). Available updates are shown as a notice, or counted as a problem if you choose so; reading them needs **Sys.Audit** on `/nodes` on current Proxmox VE (older versions required **Sys.Modify**, which PVEAuditor doesn't include) — without it the rest works and Settings says what's missing. Refreshing the package list from the app needs **Sys.Modify**. The running kernel is compared with the newest installed one (`/nodes/{node}/apt/versions`) to tell when a reboot is needed.

### Consoles

Proxmox doesn't allow API tokens to open consoles, so the console window shows the Proxmox login page the first time: log in with your Proxmox user (for example `root`, realm *Linux PAM*) and the console opens right after. The login ticket is kept for about two hours, so later consoles open directly. The password is handled by the Proxmox page itself; ProxmoxDock never sees or stores it. The user needs the console privileges (**VM.Console** for guests, **Sys.Console** for node shells). Each console window also has **Open in Browser**.

### Token expiry

Proxmox VE 9.3 can require API tokens to expire. ProxmoxDock reads its token's expiry every 6 hours from the user list (`/access/users?full=1`, which always includes the authenticated user and needs no extra privilege; a token without its own expiry uses the user's), shows it in Settings, reports a problem 7 days before it expires, and says so plainly when an expired token is rejected. If the expiry can't be read at all, Settings says so.

### Certificates

Proxmox uses a self-signed certificate by default. ProxmoxDock accepts certificates that macOS trusts (e.g. Let's Encrypt); for any other certificate it shows the SHA-256 fingerprint in Settings so you can compare it with the one in the Proxmox web interface (node → System → Certificates, `pve-ssl.pem`) before clicking **Trust This Certificate**. Only that exact certificate is then accepted — by the API client and by console windows — and if it changes, you're asked again. The token is only ever sent over HTTPS, and the secret is stored in the Keychain.

## Building

```bash
git clone https://github.com/massan71/ProxmoxDock.git
cd ProxmoxDock
open ProxmoxDock.xcodeproj
```

Then press ⌘R in Xcode. From the command line:

```bash
xcodebuild -project ProxmoxDock.xcodeproj -scheme ProxmoxDock -configuration Release -derivedDataPath build/DerivedData build
```

### Publishing a release

```bash
scripts/release.sh 1.1 notes.md
```

Sets the version, builds a clean universal Release, zips and verifies it, then asks for confirmation before committing, tagging, pushing and creating the GitHub release. If [massan71/homebrew-tap](https://github.com/massan71/homebrew-tap) is checked out next to this repository, its cask is updated and pushed too.

## Project structure

| File | Contents |
|---|---|
| `ProxmoxDock/ProxmoxAPI.swift` | API client (token auth, certificate pinning) for cluster resources, status, tasks, power, snapshots and backups |
| `ProxmoxDock/Models.swift` | Data models with lenient decoding, formatting |
| `ProxmoxDock/Store.swift` | State, refresh loop, problems and Dock badge, notifications, task tracking |
| `ProxmoxDock/Health.swift` | Health rules: storage, ZFS, SMART, HA and Ceph problems |
| `ProxmoxDock/Views.swift` | Main window: overview, guests, storage, tasks |
| `ProxmoxDock/GuestDetailView.swift` | Power, snapshots and backup for one guest |
| `ProxmoxDock/SettingsView.swift` | Settings, including certificate review |
| `ProxmoxDock/GuestConnect.swift` | Copy, SSH and browser shortcuts for guest IPs |
| `ProxmoxDock/PerformanceView.swift` | Performance windows and charts |
| `ProxmoxDock/CommunityScripts.swift` | community-scripts.org catalog: download, filtering, script paths and commands |
| `ProxmoxDock/ScriptsView.swift` | Community Scripts section and script details |
| `ProxmoxDock/NewGuestView.swift` | New VM / New Container window |
| `ProxmoxDock/ProblemFixes.swift` | Fix actions and advice for each problem, task log sheet |
| `ProxmoxDock/UpdatesView.swift` | Updates section: pending packages per node, reboot warning, refresh and upgrade |
| `ProxmoxDock/ConsoleView.swift` | Console windows: login when needed, then noVNC or xterm.js |
| `ProxmoxDock/MenuBarView.swift` | Menu bar icon and panel |
| `ProxmoxDock/App.swift` | Entry point and Dock menu |
| `ProxmoxDock/AppPresence.swift` | Open at login and Dock icon visibility |
| `ProxmoxDock/Keychain.swift` | Keychain storage for the token secret |

## License

Released under the [MIT](LICENSE) license.
