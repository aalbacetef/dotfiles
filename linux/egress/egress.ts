#!/usr/bin/env bun
/**
 * eu-egress — run selected apps through the Amsterdam egress proxy.
 *
 * The proxy is tinyproxy on the VPN droplet (infrastructure-2.0,
 * resources/vpn, role egress-proxy). It listens on the droplet's
 * tailnet address only, so this tool is useful exactly while Tailscale
 * is up. Traffic exits from the droplet's public IP (AS14061,
 * Amsterdam), which is what unblocks providers that geolocate callers.
 *
 * Everything is driven by one file: ~/.config/eu-egress/config.toml.
 * Add or remove an app there, then run `eu-egress sync` to refresh the
 * generated desktop entries.
 *
 *   eu-egress list          show configured apps
 *   eu-egress status        proxy reachability + egress IP, direct vs proxied
 *   eu-egress sync          (re)generate the "<App> (EU)" desktop entries
 *   eu-egress <app> [...]   launch a configured app through the proxy
 *   eu-egress run <cmd...>  run any command through the proxy.
 *                           Does not run an app's `before` hook, so it
 *                           cannot move a helper the command attaches to.
 */

import {
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { homedir } from "node:os";
import { basename, join, resolve } from "node:path";

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

type AppEntry = {
  /** Existing .desktop file id, e.g. "openchamber.desktop". */
  desktop?: string;
  /** Command line for shell use, e.g. "opencode" or "code --new-window". */
  command?: string;
  /** Extra arguments always appended before any caller-supplied ones. */
  args?: string[];
  /**
   * Render a "<Name> (EU)" desktop entry for a `desktop` app. Set to
   * false for apps you always start from a terminal: `eu-egress
   * <app>` keeps working either way.
   */
  menu?: boolean;
  /**
   * Command run through the proxy before the app itself. Use it when
   * the process that actually dials out is not the window (Hermes
   * Desktop attaches to a host gateway).
   */
  before?: string;
  /**
   * Substring of a live process command line. `before` runs only when
   * such a process is up and does not already have this proxy. No
   * match means the launch itself will start that process and inherit
   * the proxy, so `before` is skipped.
   */
  whenUnproxied?: string;
};

type EgressConfig = {
  proxy: { url: string; noProxy: string };
  apps: Record<string, AppEntry>;
};

type DesktopEntry = {
  exec: string;
  name: string;
  comment?: string;
  icon?: string;
  categories?: string;
  startupWmClass?: string;
  startupNotify?: string;
};

// ---------------------------------------------------------------------------
// Paths
// ---------------------------------------------------------------------------

const CONFIG_HOME = process.env.XDG_CONFIG_HOME ?? join(homedir(), ".config");
const CONFIG_PATH = join(CONFIG_HOME, "eu-egress", "config.toml");

const DATA_HOME =
  process.env.XDG_DATA_HOME ?? join(homedir(), ".local", "share");
const DESKTOP_OUT_DIR = join(DATA_HOME, "applications");

// Application ids are looked up in all of these, in order.
const DESKTOP_SEARCH_DIRS = [
  DESKTOP_OUT_DIR,
  "/usr/share/applications",
  "/var/lib/flatpak/exports/share/applications",
  join(homedir(), ".local", "share", "flatpak", "exports", "share", "applications"),
];

/** Marker written into generated entries so `sync` can prune its own output. */
const TWIN_MARKER = "X-EU-Egress=true";
const TWIN_SUFFIX = "-eu.desktop";

/** The path this script was invoked as — embedded into desktop entries. */
const SELF = resolve(process.argv[1] ?? "eu-egress");

/**
 * Prefer the stable ~/.local/bin symlink for desktop entries: it keeps
 * working if the dotfiles checkout moves, while `SELF` may be the
 * resolved file inside the repo.
 */
const LAUNCHER = Bun.which("eu-egress") ?? SELF;

// ---------------------------------------------------------------------------
// Config
// ---------------------------------------------------------------------------

function fail(message: string): never {
  console.error(`eu-egress: ${message}`);
  process.exit(1);
}

function loadConfig(): EgressConfig {
  if (!existsSync(CONFIG_PATH)) {
    fail(
      `no config at ${CONFIG_PATH}. Install the dotfiles module: make egress`,
    );
  }

  let raw: Record<string, unknown>;
  try {
    raw = Bun.TOML.parse(readFileSync(CONFIG_PATH, "utf8")) as Record<
      string,
      unknown
    >;
  } catch (error) {
    fail(`cannot parse ${CONFIG_PATH}: ${(error as Error).message}`);
  }

  const proxy = (raw.proxy ?? {}) as Record<string, unknown>;
  const url = typeof proxy.url === "string" ? proxy.url.trim() : "";
  if (!url) {
    fail(`${CONFIG_PATH}: [proxy] url is required (e.g. "http://100.64.0.1:8888")`);
  }

  const noProxyRaw = proxy["no-proxy"];
  const noProxy =
    typeof noProxyRaw === "string" && noProxyRaw.trim().length > 0
      ? noProxyRaw.trim()
      : "localhost,127.0.0.1,::1";

  const appsRaw = (raw.apps ?? {}) as Record<string, Record<string, unknown>>;
  const apps: Record<string, AppEntry> = {};
  for (const [name, entry] of Object.entries(appsRaw)) {
    if (!entry || typeof entry !== "object") {
      fail(`[apps.${name}] must be a table`);
    }
    const desktop =
      typeof entry.desktop === "string" ? entry.desktop.trim() : undefined;
    const command =
      typeof entry.command === "string" ? entry.command.trim() : undefined;
    if (!desktop && !command) {
      fail(`[apps.${name}] needs either \`desktop\` or \`command\``);
    }
    const args = Array.isArray(entry.args)
      ? entry.args.map((value) => String(value))
      : undefined;
    const menu = typeof entry.menu === "boolean" ? entry.menu : undefined;
    const before =
      typeof entry.before === "string" && entry.before.trim().length > 0
        ? entry.before.trim()
        : undefined;
    const whenUnproxiedRaw = entry["when-unproxied"];
    const whenUnproxied =
      typeof whenUnproxiedRaw === "string" && whenUnproxiedRaw.trim().length > 0
        ? whenUnproxiedRaw.trim()
        : undefined;
    if (whenUnproxied && !before) {
      fail(`[apps.${name}] when-unproxied requires before`);
    }
    apps[name] = { desktop, command, args, menu, before, whenUnproxied };
  }

  return { proxy: { url, noProxy }, apps };
}

function proxyEnv(config: EgressConfig): Record<string, string> {
  // Upper and lower case: Bun/curl read both, Python and Go read the
  // upper-case pair. `no-proxy` keeps the model calls' local side
  // (MCP servers on 127.0.0.1, ollama, etc.) off the tunnel.
  return {
    HTTP_PROXY: config.proxy.url,
    HTTPS_PROXY: config.proxy.url,
    http_proxy: config.proxy.url,
    https_proxy: config.proxy.url,
    NO_PROXY: config.proxy.noProxy,
    no_proxy: config.proxy.noProxy,
  };
}

// ---------------------------------------------------------------------------
// .desktop files (Desktop Entry spec: quoting, escapes, field codes)
// ---------------------------------------------------------------------------

/**
 * Split an Exec= value into argv. Handles the spec's quoting rules:
 * double quotes group, backslash escapes `"`, `` ` ``, `$` and `\`
 * inside a quoted argument.
 */
function splitExec(exec: string): string[] {
  const args: string[] = [];
  let current = "";
  let quoted = false;
  let started = false;

  for (let i = 0; i < exec.length; i += 1) {
    const char = exec[i];

    if (quoted && char === "\\") {
      const next = exec[i + 1];
      if (next === undefined) break;
      if (next === '"' || next === "`" || next === "$" || next === "\\") {
        current += next;
        i += 1;
      } else {
        current += char;
      }
      started = true;
      continue;
    }

    if (char === '"') {
      quoted = !quoted;
      started = true;
      continue;
    }

    if (!quoted && (char === " " || char === "\t")) {
      if (started) {
        args.push(current);
        current = "";
        started = false;
      }
      continue;
    }

    current += char;
    started = true;
  }

  if (started) args.push(current);
  return args;
}

/** Drop Desktop Entry field codes (`%f`, `%U`, ...) from one token. */
function stripFieldCodes(token: string): string {
  return token
    .replaceAll("%%", "\u0000")
    .replace(/%[fFuUdDnNickvm]/g, "")
    .replaceAll("\u0000", "%");
}

/**
 * Which field code the twin entry should forward. `%U` is what GUI
 * launchers emit for apps that take files/URLs; falling back to the
 * original's own flavour keeps a file-manager "open with" working.
 */
function forwardFieldCode(exec: string): string {
  if (/%[Uu]/.test(exec)) return "%U";
  if (/%[Ff]/.test(exec)) return "%F";
  return "";
}

/** Quote one argv token for an Exec= line. */
function quoteExecArg(token: string): string {
  if (/^[A-Za-z0-9_@%+=:,./-]+$/.test(token)) return token;
  const escaped = token.replace(/(["`$\\])/g, "\\$1");
  return `"${escaped}"`;
}

function parseDesktopFile(path: string): DesktopEntry | null {
  const lines = readFileSync(path, "utf8").split(/\r?\n/);
  let inDesktopEntry = false;
  const values = new Map<string, string>();

  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;

    if (trimmed.startsWith("[") && trimmed.endsWith("]")) {
      inDesktopEntry = trimmed === "[Desktop Entry]";
      continue;
    }
    if (!inDesktopEntry) continue;

    const eq = trimmed.indexOf("=");
    if (eq === -1) continue;
    const key = trimmed.slice(0, eq).trim();
    const value = trimmed.slice(eq + 1).trim();
    if (!values.has(key)) values.set(key, value);
  }

  const exec = values.get("Exec");
  if (!exec) return null;

  return {
    exec,
    name: values.get("Name") ?? basename(path, ".desktop"),
    comment: values.get("Comment"),
    icon: values.get("Icon"),
    categories: values.get("Categories"),
    startupWmClass: values.get("StartupWMClass"),
    startupNotify: values.get("StartupNotify"),
  };
}

function findDesktopFile(id: string): string | null {
  for (const dir of DESKTOP_SEARCH_DIRS) {
    const candidate = join(dir, id);
    if (existsSync(candidate)) return candidate;
  }
  return null;
}

function appCommand(appName: string, app: AppEntry, extra: string[]): string[] {
  let base: string[];

  if (app.command) {
    base = splitExec(app.command).map(stripFieldCodes);
  } else if (app.desktop) {
    const path = findDesktopFile(app.desktop);
    if (!path) {
      fail(`[apps.${appName}] desktop file not found: ${app.desktop}`);
    }
    const entry = parseDesktopFile(path);
    if (!entry) fail(`cannot read Exec= from ${path}`);
    base = splitExec(entry.exec).map(stripFieldCodes).filter(Boolean);
  } else {
    fail(`[apps.${appName}] has neither desktop nor command`);
  }

  if (base.length === 0) fail(`[apps.${appName}] resolved to an empty command`);

  return [...base, ...(app.args ?? []), ...extra];
}

// ---------------------------------------------------------------------------
// Commands
// ---------------------------------------------------------------------------

function commandList(config: EgressConfig): number {
  const names = Object.keys(config.apps).sort();
  if (names.length === 0) {
    console.log(`No apps configured in ${CONFIG_PATH}`);
    return 0;
  }

  console.log(`proxy  ${config.proxy.url}`);
  console.log(`config ${CONFIG_PATH}`);
  console.log("");
  for (const name of names) {
    const app = config.apps[name];
    if (app.desktop) {
      const found = findDesktopFile(app.desktop);
      const state = found ? found.replace(homedir(), "~") : "MISSING";
      const menu = app.menu === false ? "terminal only" : "menu entry";
      console.log(
        `${name.padEnd(16)} desktop:${app.desktop}  -> ${state}  (${menu})`,
      );
    } else {
      console.log(`${name.padEnd(16)} command:${app.command}`);
    }
    if (app.before) {
      const gate = app.whenUnproxied
        ? `when "${app.whenUnproxied}" is up without the proxy (${proxyOwnerState(config, app.whenUnproxied)})`
        : "always";
      console.log(`${"".padEnd(16)} before:${app.before}  (${gate})`);
    }
  }
  return 0;
}

function commandSync(config: EgressConfig): number {
  mkdirSync(DESKTOP_OUT_DIR, { recursive: true });

  const generated = new Set<string>();
  let failures = 0;

  for (const [name, app] of Object.entries(config.apps)) {
    // Terminal-only apps still resolve their Exec through the desktop
    // file at launch time; they just don't get a menu twin.
    if (!app.desktop || app.menu === false) continue;

    const sourcePath = findDesktopFile(app.desktop);
    if (!sourcePath) {
      console.error(`eu-egress: ${name}: desktop file not found (${app.desktop})`);
      failures += 1;
      continue;
    }

    const source = parseDesktopFile(sourcePath);
    if (!source) {
      console.error(`eu-egress: ${name}: no usable Exec= in ${sourcePath}`);
      failures += 1;
      continue;
    }

    const twinId = `${name}${TWIN_SUFFIX}`;
    const twinPath = join(DESKTOP_OUT_DIR, twinId);
    generated.add(twinId);

    const exec = [
      quoteExecArg(LAUNCHER),
      "launch",
      quoteExecArg(name),
    ].join(" ");
    const fieldCode = forwardFieldCode(source.exec);
    const execLine = fieldCode ? `${exec} ${fieldCode}` : exec;

    const lines = [
      "[Desktop Entry]",
      "Type=Application",
      `Name=${source.name} (EU)`,
      `Comment=${source.comment ?? "Routed through the Amsterdam egress proxy"}`,
      `Exec=${execLine}`,
    ];
    if (source.icon) lines.push(`Icon=${source.icon}`);
    lines.push("Terminal=false");
    if (source.categories) lines.push(`Categories=${source.categories}`);
    if (source.startupWmClass) {
      lines.push(`StartupWMClass=${source.startupWmClass}`);
    }
    if (source.startupNotify === "true") lines.push("StartupNotify=true");
    // Marker order matters only for pruning; keep it on its own line.
    lines.push(TWIN_MARKER);
    lines.push("");

    const next = lines.join("\n");
    if (!existsSync(twinPath) || readFileSync(twinPath, "utf8") !== next) {
      writeFileSync(twinPath, next, "utf8");
      console.log(`synced  ${twinId}`);
    } else {
      console.log(`ok      ${twinId}`);
    }
  }

  // Prune twins whose app left the config. Only files carrying our
  // marker are touched, so hand-written desktop entries are safe.
  for (const file of readdirSync(DESKTOP_OUT_DIR)) {
    if (!file.endsWith(TWIN_SUFFIX) || generated.has(file)) continue;
    const path = join(DESKTOP_OUT_DIR, file);
    const content = readFileSync(path, "utf8");
    if (!content.includes(TWIN_MARKER)) continue;
    unlinkSync(path);
    console.log(`removed ${file}`);
  }

  return failures === 0 ? 0 : 1;
}

function commandRun(config: EgressConfig, argv: string[]): number {
  if (argv.length === 0) fail("run: no command given");
  return spawnProxied(config, argv);
}

function commandLaunch(
  config: EgressConfig,
  appName: string,
  extra: string[],
): number {
  const app = config.apps[appName];
  if (!app) {
    const known = Object.keys(config.apps).sort().join(", ") || "(none)";
    fail(`unknown app "${appName}". Configured: ${known}`);
  }
  if (app.before && shouldRunBefore(config, app)) {
    const prep = splitExec(app.before);
    console.error(
      `eu-egress: ${appName}: running through the proxy first: ${prep.join(" ")}`,
    );
    const code = spawnProxied(config, prep);
    if (code !== 0) return code;
  }
  return spawnProxied(config, appCommand(appName, app, extra));
}

/**
 * A window launched with the proxy still attaches to a helper that was
 * started earlier, on the direct path. `before` exists to restart that
 * helper. Skip it when the helper is absent (the launch inherits the
 * proxy) or already on this proxy (a second click must not interrupt it).
 */
function shouldRunBefore(config: EgressConfig, app: AppEntry): boolean {
  if (!app.whenUnproxied) return true;
  return proxyOwnerState(config, app.whenUnproxied) === "direct";
}

function proxyOwnerState(
  config: EgressConfig,
  needle: string,
): "absent" | "proxied" | "direct" {
  let saw = false;
  let unproxied = false;
  for (const pid of readdirSync("/proc")) {
    if (!/^\d+$/.test(pid) || pid === String(process.pid)) continue;
    if (!cmdlineIncludes(pid, needle)) continue;
    saw = true;
    if (!processHasProxy(pid, config.proxy.url)) unproxied = true;
  }
  if (!saw) return "absent";
  return unproxied ? "direct" : "proxied";
}

function cmdlineIncludes(pid: string, needle: string): boolean {
  try {
    const raw = readFileSync(`/proc/${pid}/cmdline`, "utf8").replaceAll(
      "\0",
      " ",
    );
    return raw.includes(needle);
  } catch {
    return false;
  }
}

function processHasProxy(pid: string, proxyUrl: string): boolean {
  let raw: string;
  try {
    raw = readFileSync(`/proc/${pid}/environ`).toString();
  } catch {
    return false;
  }
  for (const entry of raw.split("\0")) {
    const eq = entry.indexOf("=");
    if (eq === -1) continue;
    const key = entry.slice(0, eq);
    if (
      key !== "HTTPS_PROXY" &&
      key !== "https_proxy" &&
      key !== "HTTP_PROXY" &&
      key !== "http_proxy"
    ) {
      continue;
    }
    if (entry.slice(eq + 1) === proxyUrl) return true;
  }
  return false;
}

function spawnProxied(config: EgressConfig, cmd: string[]): number {
  let result: ReturnType<typeof Bun.spawnSync>;
  const env: Record<string, string> = {};
  for (const [key, value] of Object.entries(process.env)) {
    if (value !== undefined) env[key] = value;
  }
  for (const key of GPU_ENV_KEYS) delete env[key];
  Object.assign(env, proxyEnv(config));

  try {
    result = Bun.spawnSync({
      cmd,
      env,
      stdio: ["inherit", "inherit", "inherit"],
    });
  } catch (error) {
    fail(`cannot run ${cmd[0]}: ${(error as Error).message}`);
  }
  return result.exitCode ?? 1;
}

async function probeProxy(url: string): Promise<string> {
  const parsed = new URL(url);
  const port = Number(parsed.port || (parsed.protocol === "https:" ? 443 : 80));
  const timer = setTimeout(() => process.exit(2), 5000);
  try {
    const socket = await Bun.connect({
      hostname: parsed.hostname,
      port,
      socket: {
        data() {},
        open(stream) {
          stream.end();
        },
      },
    });
    clearTimeout(timer);
    return `reachable (${parsed.hostname}:${port})`;
  } catch (error) {
    clearTimeout(timer);
    return `UNREACHABLE (${parsed.hostname}:${port}): ${(error as Error).message}`;
  }
}

async function egressInfo(): Promise<{ ip: string; country: string } | null> {
  try {
    const response = await fetch("https://ipinfo.io/json", {
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) return null;
    const data = (await response.json()) as { ip?: string; country?: string };
    return { ip: data.ip ?? "?", country: data.country ?? "?" };
  } catch {
    return null;
  }
}

/** Env vars that decide whether a child's traffic is proxied. */
const PROXY_ENV_KEYS = [
  "HTTP_PROXY",
  "HTTPS_PROXY",
  "http_proxy",
  "https_proxy",
  "ALL_PROXY",
  "all_proxy",
];

/**
 * niri exports the nixGL driver environment to every process it spawns, and a
 * terminal started from niri keeps it. The apps proxied here are host packages
 * (OpenChamber is Electron), and host binaries cannot load nix Mesa — it is
 * built against glibc 2.38+, so ANGLE dies with
 *
 *   Could not dlopen native EGL: GLIBC_2.38 not found
 *   Exiting GPU process due to errors during initialization
 *
 * and the GPU process never starts. Drop these so the child uses the
 * distribution's driver stack, the same thing `gpu-clean` does by hand.
 */
const GPU_ENV_KEYS = [
  "LD_LIBRARY_PATH",
  "LIBGL_DRIVERS_PATH",
  "LIBVA_DRIVERS_PATH",
  "GBM_BACKENDS_PATH",
  "__EGL_VENDOR_LIBRARY_FILENAMES",
];

/**
 * Ask a child copy of this script where traffic exits. Running the
 * probe out-of-process keeps the two readings independent: Bun fixes
 * the proxy choice when fetch first runs in a process.
 */
function probeEgress(overrides: Record<string, string>) {
  const env: Record<string, string> = {};
  for (const [key, value] of Object.entries(process.env)) {
    if (value !== undefined) env[key] = value;
  }
  for (const key of PROXY_ENV_KEYS) delete env[key];
  Object.assign(env, overrides);

  const result = Bun.spawnSync({
    cmd: [SELF, "__probe"],
    env,
    stdout: "pipe",
    stderr: "ignore",
  });
  if (result.exitCode !== 0) return null;

  try {
    return JSON.parse(result.stdout.toString()) as {
      ip: string;
      country: string;
    };
  } catch {
    return null;
  }
}

async function commandStatus(config: EgressConfig): Promise<number> {
  console.log(`config      ${CONFIG_PATH}`);
  console.log(`proxy       ${config.proxy.url}`);
  console.log(`no-proxy    ${config.proxy.noProxy}`);
  console.log(`apps        ${Object.keys(config.apps).sort().join(", ") || "(none)"}`);
  console.log("");

  const reachable = await probeProxy(config.proxy.url);
  console.log(`proxy check ${reachable}`);
  if (!reachable.startsWith("reachable")) return 1;

  // Each reading runs in its own child process. Bun caches the proxy
  // setting for the lifetime of a process once fetch runs, so probing
  // twice in-process would report the first result twice.
  const direct = probeEgress({});
  const proxied = probeEgress(proxyEnv(config));

  console.log(
    `direct      ${direct ? `${direct.ip} (${direct.country})` : "unreachable"}`,
  );
  console.log(
    `via proxy   ${proxied ? `${proxied.ip} (${proxied.country})` : "unreachable"}`,
  );

  if (!proxied) return 1;
  if (direct && proxied.ip === direct.ip) {
    console.log("");
    console.log("warning: proxied and direct egress look identical — is the proxy in front of the tailnet?");
  }
  return 0;
}

function usage(): number {
  console.log(`eu-egress — route selected apps through the Amsterdam egress proxy

usage:
  eu-egress list                show configured apps
  eu-egress status              proxy reachability + egress IP comparison
  eu-egress sync                (re)generate the "<App> (EU)" desktop entries
  eu-egress <app> [args...]     launch a configured app through the proxy
  eu-egress run <command...>    run any command through the proxy
  eu-egress launch <app> [...]  what the desktop entries call

config:  ${CONFIG_PATH}
source:  ${SELF}`);
  return 0;
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

async function main(argv: string[]): Promise<number> {
  const [command, ...rest] = argv;

  if (!command || command === "help" || command === "--help" || command === "-h") {
    return usage();
  }

  // Internal: print this process's egress identity as JSON. Used by
  // `eu-egress status` to get one reading per proxy configuration.
  if (command === "__probe") {
    const info = await egressInfo();
    if (!info) return 1;
    console.log(JSON.stringify(info));
    return 0;
  }

  const config = loadConfig();

  switch (command) {
    case "list":
      return commandList(config);
    case "status":
      return commandStatus(config);
    case "sync":
      return commandSync(config);
    case "run":
      return commandRun(config, rest);
    case "launch": {
      const [appName, ...extra] = rest;
      if (!appName) fail("launch: no app name given");
      return commandLaunch(config, appName, extra);
    }
    default: {
      // Shorthand: `eu-egress opencode ...`
      if (Object.hasOwn(config.apps, command)) {
        return commandLaunch(config, command, rest);
      }
      fail(`unknown command "${command}". Try: eu-egress help`);
    }
  }
}

process.exit(await main(process.argv.slice(2)));
