<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="mac-ports app icon">
</p>

<h1 align="center">mac-ports</h1>

<p align="center">
  A native macOS menu-bar app that makes every server on your remote machine
  reachable on your Mac, automatically.
</p>

---

Start a dev server on your Linux box, and a few seconds later it answers at
`http://localhost:<same port>` on your Mac. Stop it, and the forward goes away.
No `-L` flags and no editing `~/.ssh/config` every time a new app starts.

```
home-pc                              your Mac
───────                              ────────
vite      127.0.0.1:5174   ──ssh──▶  localhost:5174
bun       127.0.0.1:3100   ──ssh──▶  localhost:3100
postgres  127.0.0.1:5432   ──ssh──▶  localhost:5432
(new)     127.0.0.1:4999   ──ssh──▶  localhost:4999   ← appears within ~3 s
```

## Features

### Lives in the menu bar
- A small icon in the top bar shows **how many ports are forwarded**, and turns into
  a warning sign when a host is unreachable or refuses the sign-in.
- No Dock icon and no windows in the way. Click the icon to open the port list.

### Automatic forwarding
- Polls the host's listening TCP ports every **3 seconds** over a single SSH
  connection, and forwards each one to the **same port** on your Mac.
- New servers are picked up on their own, and forwards are removed when the
  server stops.
- **Auto-forward** can be switched off per host. Every port is still listed, and
  you turn on only the ones you want.
- Optional **notification** when a new port is forwarded ("localhost:5174 is ready").

### A port list that tells you what's what
- Each row shows the port, the **process name** (`node`, `bun`, `adb`…) or the
  **Docker container name** for published container ports.
- An **open-in-browser** button appears on ports that answer HTTP.
- On/off switch per port. Your choice is remembered.
- Grouped into **Forwarded**, **Needs attention** and **Not forwarded**, with a
  filter box to search by port or process.
- Right-click a row to copy `localhost:<port>`, the full URL or the remote target.

### Handles port clashes
- If a port is already taken on your Mac (for example OrbStack on 8080), the row
  says **who** is using it and offers a one-click **"Use 8081"**, which forwards to
  the next free local port.
- Remaps are saved and listed in Settings, with a reset button.

### Skips the noise
- Ignores SSH, DNS and printing ports (22, 53, 631) by default.
- Hides Linux **ephemeral ports** (32768–60999), where editors, language servers
  and browsers open random internal ports.
- Per-host **Never forward** and **Always forward** lists. One click on an
  ignored port forwards it anyway.

### Pinned forwards
- Forward targets the port scan can't see, such as containers on the Docker
  bridge (`172.17.0.2:3301`), with your own labels.
- Each pinned forward has its own on/off switch.

### Several hosts
- Hosts are read from your **`~/.ssh/config`** (including `Include` files). You
  can also add any `user@address` by hand.
- Switch hosts from the popover. Each host can connect when the app starts.

### Recovers on its own
- Reconnects automatically with backoff (2 s up to 30 s) when the network drops
  or the remote machine reboots, and restores every forward.
- Clear screens for **host unreachable** and **sign-in refused**, with the actual
  SSH error and a **Retry** button.
- Cleans up SSH connections left behind by a crash, so they never hold your ports.

### Uses your SSH setup, nothing new to trust
- Runs the system `/usr/bin/ssh`, so your config, keys, agent and `known_hosts`
  work as they do in Terminal. mac-ports stores no passwords or keys.
- Forwards listen on **127.0.0.1 only**, so they aren't exposed to your network.
- **Open at login** switch in Settings.

## Install

1. Download `mac-ports-<version>.dmg` from
   [Releases](https://github.com/ipkalid/mac-ports/releases) and open it.
2. Drag **MacPorts** into **Applications**.
3. The app isn't notarized, so macOS blocks the first launch. Right-click
   MacPorts in Applications → **Open** → **Open**, or run:
   ```sh
   xattr -dr com.apple.quarantine /Applications/MacPorts.app
   ```

## Requirements
- macOS 15 or later.
- `ssh <host>` must work **without a password prompt** (key + agent). mac-ports
  runs ssh with `BatchMode=yes`, so it can't answer prompts.
- Remote host: Linux with `ss`, or any system with `lsof`. `docker` is optional
  and only used for container names.

## Build from source
Requires Xcode or a Swift 6 toolchain.
```sh
make app       # build/MacPorts.app
make run       # build and open
make install   # copy to /Applications and open
make dmg VERSION=1.0.0   # build/mac-ports-1.0.0.dmg
```
Open `Package.swift` in Xcode to edit and debug.

### Make a release
```sh
make dmg VERSION=1.1.0
gh release create v1.1.0 build/mac-ports-1.1.0.dmg
```

## How it works
For each connected host, mac-ports starts one SSH **ControlMaster** connection.
Every 3 seconds it runs `ss -tlnpH` (or `lsof`) and `docker ps` over that
connection. It compares the result with what is forwarded, and then adds or
removes forwards with `ssh -O forward` / `ssh -O cancel`. Only ports bound to
loopback or all interfaces are considered, since those are the ones reachable
as `localhost` on the host.

## Files
- Settings: `~/Library/Application Support/mac-ports/config.json`
- SSH control sockets: `~/Library/Application Support/mac-ports/<host>-<pid>.sock`

## Project layout
```
Sources/MacPorts/
  MacPortsApp.swift          app entry, menu-bar icon, quit handling
  Models/Models.swift        HostConfig, PortRow, ConnectionStatus
  SSH/HostSession.swift      connection loop, port scan, forward/cancel
  SSH/PortScanner.swift      parses ss / lsof / docker output
  SSH/LocalPorts.swift       local port checks, HTTP probe
  SSH/SSHConfigParser.swift  reads hosts from ~/.ssh/config
  Store/AppStore.swift       hosts, settings, persistence
  UI/                        popover, port rows, settings window
scripts/
  bundle.sh                  builds and signs MacPorts.app
  make-dmg.sh                packages the release DMG
  make-icon.swift            renders the app icon
```
