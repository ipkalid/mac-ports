# mac-ports

A native macOS menu-bar app that forwards ports from SSH hosts to your Mac.

Pick a host from `~/.ssh/config` (or add `user@address`). mac-ports keeps one SSH
connection open, lists the host's listening TCP ports every 3 seconds, and forwards
each one to the same port on this Mac (`localhost:<port>`). Start a dev server on
the remote machine and it is reachable here a few seconds later; stop it and the
forward goes away.

## Features
- Menu-bar popover: per-port on/off switches, process and Docker container names,
  open-in-browser for ports that answer HTTP, filter box.
- Auto-forward new ports, per host. Turn it off to forward ports by hand.
- Conflicts: if a local port is taken (for example by OrbStack), one click forwards
  to the next free port instead.
- Ignores SSH/DNS/CUPS and Linux ephemeral ports (32768–60999) by default; per-host
  "never" and "always" lists.
- Pinned forwards for targets the scan can't see (e.g. `172.17.0.2:3301` on the Docker bridge).
- Reconnects with backoff; clear error screens for unreachable hosts and refused keys.
- Notifications for newly forwarded ports; open at login.

## Requirements
- macOS 15+, Xcode / Swift 6 toolchain.
- `ssh <host>` must work without a password prompt (key + agent). mac-ports runs
  `/usr/bin/ssh` with `BatchMode=yes`, so it uses your config, keys and known_hosts.
- Remote: Linux with `ss` (or any host with `lsof`). `docker` is optional, for container names.

## Build
```sh
make app       # build/MacPorts.app
make run       # build and open
make install   # copy to /Applications and open
```
Open `Package.swift` in Xcode to edit and debug.

## Files
- Settings: `~/Library/Application Support/mac-ports/config.json`
- SSH control sockets: `~/Library/Application Support/mac-ports/<host>.sock`

## Layout
```
Sources/MacPorts/
  MacPortsApp.swift        app entry, menu-bar label
  Models/Models.swift      HostConfig, PortRow, ConnectionStatus
  SSH/HostSession.swift    connection loop, scan, forward/cancel reconcile
  SSH/PortScanner.swift    ss / lsof / docker output parsing
  SSH/LocalPorts.swift     local port checks, HTTP probe
  SSH/SSHConfigParser.swift
  Store/AppStore.swift     hosts, settings, persistence
  UI/                      popover, port rows, settings window
scripts/bundle.sh          builds and signs the .app
```

## Install from a release
1. Download `mac-ports-<version>.dmg` from the repo's Releases page and open it.
2. Drag **MacPorts** into **Applications**.
3. The app is not notarized, so the first launch is blocked. Either right-click
   MacPorts in Applications → **Open** → **Open**, or run:
   `xattr -dr com.apple.quarantine /Applications/MacPorts.app`

## Make a release
```sh
make dmg VERSION=1.0.0          # build/mac-ports-1.0.0.dmg
gh release create v1.0.0 build/mac-ports-1.0.0.dmg
```
