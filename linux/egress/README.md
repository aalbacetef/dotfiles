# egress

Route selected apps through the Amsterdam VPN droplet, so provider APIs that
geoblock the local country see a Dutch IP instead.

This is the *per-app* option: only the apps you list go through the proxy.
Everything else (browser, package manager, SSH) keeps using the local
connection, and the VPN-only URLs keep working exactly as before.

```
app on this laptop  →  HTTPS_PROXY=http://100.64.0.1:8888
                    →  Tailscale WireGuard
                    →  tinyproxy on vpn-droplet (Amsterdam)
                    →  public internet from 159.65.195.111
```

The proxy is deployed from `infrastructure-2.0`, `resources/vpn`, role
`egress-proxy`. It binds the droplet's tailnet address only, so it only
exists while Tailscale is up.

## Install

```bash
make egress        # from the dotfiles root
```

That symlinks:

- `egress.ts` → `~/.local/bin/eu-egress`
- `config.toml` → `~/.config/eu-egress/config.toml`

and renders the `(EU)` desktop entries for the apps in the config.

## Adding an app

Edit `config.toml` (the symlinked file, so the change lives here):

```toml
[apps.<name>]
desktop = "thunderbird.desktop"   # stdout: eu-egress <name>; menu entry unless menu = false
# or
command = "some-cli --flag"       # shell: eu-egress <name> [args...]
# optional, when the process that dials out is not the window:
before = "some-helper restart"
when-unproxied = "helper run"    # run before only if that process is up without the proxy
```

Then:

```bash
eu-egress sync      # (re)write the entries; removes ones for apps you dropped
eu-egress list      # what is configured and where each desktop file resolved
eu-egress status    # proxy reachable? direct vs proxied egress IP
```

## Launching

- Terminal: `eu-egress <name>` — e.g. `eu-egress openchamber`.
- Menu: the generated `<App> (EU)` entry, for apps that keep `menu = true`.
  Set `menu = false` for anything you always start from a terminal.

A process only inherits the proxy if it is *started* through this tool — a
running app cannot be switched. Quit it and relaunch from `eu-egress`.

`eu-egress run <cmd>` is the same rule and nothing more: it proxies that
command, not a helper the command attaches to. Hermes Desktop is the case
that bites. Provider calls (including xAI OAuth) are made by the host
`gateway run` process. `eu-egress run hermes desktop` puts the proxy on the
window, the window attaches to the gateway that is already up, and the
region block stays. `eu-egress hermes` restarts that gateway through the
proxy first, then opens the window. A live turn is interrupted; a gateway
already on this proxy is left alone.

## Why the desktop twin

The generated entry (`<name>-eu.desktop`, only when `menu` is true) calls
`eu-egress launch <name>`, which reads the *current* `Exec=` from the original
desktop file at launch time and re-runs it with the proxy environment. So:

- the original launcher is untouched — use it when you want the direct path;
- an AppImage/package update that rewrites its own desktop file keeps working
  (no stale binary paths in the twin);
- removing the app from `config.toml` and running `sync` deletes the twin
  (only files carrying the `X-EU-Egress=true` marker are ever removed).

An app only inherits the proxy if it is *started* through the launcher — a
running process cannot be switched. Quit and relaunch from the `(EU)` entry.

## Notes

- `no-proxy` in the config keeps `localhost`/`127.0.0.1` off the tunnel, which
  matters because MCP servers (vault, gopls) and ollama run locally.
- Bun honours `HTTPS_PROXY`/`https_proxy`; it does **not** honour `ALL_PROXY`
  or SOCKS proxies, which is why the droplet runs an HTTP CONNECT proxy.
- If a provider still refuses service, check `eu-egress status` first: the
  `via proxy` line must show `159.65.195.111 (NL)`.
