# LineHX - unified installer for Arch / NixOS / macOS / Windows
# Build:
#   Arch:   nim c -d:release -o:LineHX-arch-linux install.nim
#   NixOS:  nim c -d:release -o:LineHX-nixos install.nim
#           (if nim not in PATH: nix-shell -p nim nimble gcc --run 'nim c -d:release -o:LineHX-nixos install.nim')
#   macOS:  nim c -d:release -o:LineHX-macos-m5 install.nim
#   Win:    nim c -d:mingw --os:windows --cpu:amd64 --gcc.exe:x86_64-w64-mingw32-gcc --gcc.linkerexe:x86_64-w64-mingw32-gcc -o:LineHX-windows.exe install.nim
# Run:
#   ./LineHX-arch-linux --obelisk --theme --clean --confirm
#   ./LineHX-nixos --theme --kde --clean --confirm
#   ./LineHX-nixos --theme --clean --confirm --skip-build   # Home Manager owns hx
#   ./LineHX-macos-m5 --theme --obelisk --clean --confirm

import os, osproc, strutils, parseopt, times

const ConfigTemplate = staticRead("assets/config.toml")
const InitScm = staticRead("assets/init.scm")
const Plugins = staticRead("assets/plugins.txt")
const LineTheme = staticRead("assets/themes/astrodark.toml")

var withObelisk = false
var withTheme = false
var cleanMode = false
var addonMode = false
var confirm = false
var verbose = false
var skipBuild = false
var useKde = false
var useGnome = false
var customTerminal = ""

proc showHelp() =
  echo """
LineHX installer
  --obelisk           Install Obelisk.hx (Obsidian for Helix)
  --theme             Install astrodark theme (opt-in, like --obelisk)
  --clean             Wipe ~/.config/helix and reinstall (backup first)
  --addon             Keep existing config, only add LineHX files
  --kde               Linux: use konsole instead of foot
  --gnome             Linux: use gnome-terminal instead of foot
  --terminal=<name>   Override terminal: kitty, alacritty, wezterm, foot, konsole, etc.
  --confirm           Skip prompts (assume yes)
  --verbose           Show full command output
  --skip-build        Skip helix-steel build, only install config + plugins
  --help              Show this
OS defaults (no flag):
  Windows -> wt (Windows Terminal)
  macOS   -> open -a Terminal
  Arch    -> foot (or konsole with --kde, gnome-terminal with --gnome)
  NixOS   -> foot (or konsole with --kde, gnome-terminal with --gnome)
NixOS:
  If you use Home Manager, add helix-steel to home.packages,
  run home-manager switch, then run installer with --skip-build.
  If you don't use Home Manager, installer builds hx via nix-shell.
"""
  quit(0)

for kind, key, val in getopt():
  case kind
  of cmdLongOption, cmdShortOption:
    case key
    of "obelisk": withObelisk = true
    of "theme": withTheme = true
    of "clean": cleanMode = true
    of "addon": addonMode = true
    of "kde": useKde = true
    of "gnome": useGnome = true
    of "terminal": customTerminal = val
    of "confirm", "y": confirm = true
    of "verbose", "v": verbose = true
    of "skip-build": skipBuild = true
    of "help", "h": showHelp()
    else: discard
  else: discard

if not cleanMode and not addonMode:
  cleanMode = true # default = clean

proc run(cmd: string): int =
  if verbose: echo ">> ", cmd
  else: echo ">> ", cmd.split(" ")[0..min(2, cmd.split(" ").high)].join(" "), "..."
  let code = execCmd(cmd)
  if code != 0:
    echo "WARN: command failed (", code, "): ", cmd
  return code

proc ask(msg: string): bool =
  if confirm: return true
  stdout.write(msg & " [y/N] ")
  let ans = readLine(stdin).strip().toLowerAscii()
  return ans == "y" or ans == "yes"

proc helixDir(): string =
  when defined(windows):
    return getEnv("APPDATA") / "helix"
  else:
    return getHomeDir() / ".config" / "helix"

proc cogsDir(): string =
  when defined(windows):
    return getEnv("APPDATA") / "steel" / "cogs"
  else:
    return getHomeDir() / ".local" / "share" / "steel" / "cogs"

proc backupConfig(dir: string) =
  if dirExists(dir):
    let ts = $now().toTime().toUnix()
    let bak = dir & ".bak-" & ts
    echo "Backing up ", dir, " -> ", bak
    moveDir(dir, bak)

# --- NixOS detection (generic, no hardcoded user) ---
proc isNixOS(): bool =
  if fileExists("/etc/os-release"):
    let osRelease = readFile("/etc/os-release")
    return "ID=nixos" in osRelease or "ID_LIKE=nixos" in osRelease
  return false

# --- Home Manager detection (generic paths only) ---
proc hasHomeManagerConfig(): bool =
  let home = getHomeDir()
  return fileExists(home / "nix-config" / "home.nix") or
         fileExists(home / ".config" / "home-manager" / "home.nix") or
         fileExists(home / ".config" / "nix" / "home.nix") or
         fileExists(home / "flake.nix") or
         fileExists(home / ".config" / "home-manager" / "flake.nix")

proc hasHx(): bool =
  return findExe("hx") != "" or
         fileExists(getHomeDir() / ".local" / "bin" / "hx") or
         fileExists(getHomeDir() / ".nix-profile" / "bin" / "hx")

# --- OS-specific terminal ---
proc terminalCmd(): string =
  if customTerminal.len > 0:
    return customTerminal
  when defined(windows):
    return "wt"
  elif defined(macosx):
    return "open -a Terminal"
  else:
    # Arch / NixOS / Linux
    if useKde: return "konsole"
    if useGnome: return "gnome-terminal"
    return "foot"

proc buildConfig(): string =
  var cfg = ConfigTemplate
  let themeLine = if withTheme: "theme = \"astrodark\"" else: "# theme not installed (use --theme)"
  cfg = cfg.replace("{{THEME_LINE}}", themeLine)
  cfg = cfg.replace("{{TERMINAL_CMD}}", terminalCmd())
  return cfg

proc buildHxViaNixShell() =
  if findExe("nix") == "":
    echo "nix not found. Install Nix first, or use --skip-build if hx is already installed."
    quit(1)
  if not dirExists("/tmp/helix-steel"):
    discard run("git clone https://github.com/mattwparas/helix.git /tmp/helix-steel")
  discard run("cd /tmp/helix-steel && git switch steel-event-system && nix-shell -p cargo rustc pkg-config openssl libgit2 --run 'cargo xtask steel'")
  createDir(getHomeDir() / ".local" / "bin")
  if fileExists("/tmp/helix-steel/target/release/hx"):
    copyFile("/tmp/helix-steel/target/release/hx", getHomeDir() / ".local" / "bin" / "hx")
    echo "Copied hx -> ~/.local/bin/hx"
    echo "Make sure ~/.local/bin is in PATH: export PATH=\"$HOME/.local/bin:$PATH\""
  else:
    echo "Build finished but /tmp/helix-steel/target/release/hx not found."
    echo "Check build output above, or run with --verbose"
    echo "Tip: declarative NixOS users can add helix-steel to home.nix / configuration.nix and use --skip-build"

# --- main ---
echo "=== LineHX installer ==="
when defined(windows): echo "OS: Windows"
elif defined(macosx): echo "OS: macOS"
else:
  when defined(linux):
    if isNixOS():
      echo "OS: NixOS"
    else:
      echo "OS: Linux / Arch"
  else:
    echo "OS: Linux"

let hdir = helixDir()
let cdir = cogsDir()
echo "Helix config: ", hdir
echo "Cogs: ", cdir
echo "Mode: ", if cleanMode: "clean" else: "addon", " | Obelisk: ", withObelisk, " | Theme: ", withTheme, " | Terminal: ", terminalCmd()

if not ask("Install LineHX?"): quit(0)

# 1. Helix-steel
if not skipBuild:
  when defined(windows):
    echo "[1/5] Installing helix-steel via cargo..."
    discard run("cargo install --git https://github.com/mattwparas/helix --branch steel-event-system helix-term --bin hx")
  elif defined(macosx):
    echo "[1/5] Installing helix-steel via cargo xtask..."
    if not dirExists("/tmp/helix-steel"):
      discard run("git clone https://github.com/mattwparas/helix.git /tmp/helix-steel")
    discard run("cd /tmp/helix-steel && git switch steel-event-system && cargo xtask steel")
  else:
    # Linux: NixOS vs Arch
    if isNixOS():
      echo "[1/5] NixOS: installing helix-steel..."
      # Generic order: 1) already have hx? 2) Home Manager? 3) nix-shell build
      if hasHx():
        echo "hx already installed, skipping build."
      elif hasHomeManagerConfig():
        echo "Found Home Manager config (home.nix / flake.nix)."
        echo "Recommended: add helix-steel to home.packages, run home-manager switch,"
        echo "then run installer with --skip-build."
        echo ""
        if ask("hx not found yet. Build via nix-shell anyway (for testing)?"):
          buildHxViaNixShell()
        else:
          echo "Skipping hx build. Run installer again with --skip-build after home-manager switch."
          echo "Continuing with config + plugins only..."
      else:
        # Generic NixOS user, no Home Manager
        echo "No Home Manager config found, building hx via nix-shell..."
        buildHxViaNixShell()
    else:
      echo "[1/5] Arch: checking helix-steel-git..."
      let qo = execProcess("pacman -Qo /usr/bin/hx 2>&1")
      if "helix-steel-git" notin qo:
        echo "Installing helix-steel-git via yay/paru..."
        if findExe("yay") != "":
          discard run("yay -S helix-steel-git --noconfirm")
        elif findExe("paru") != "":
          discard run("paru -S helix-steel-git --noconfirm")
        else:
          echo "No yay/paru found. Install manually: yay -S helix-steel-git"
          quit(1)
      else:
        echo "helix-steel-git already installed."

# 2. Forge
echo "[2/5] Installing forge..."
when defined(windows):
  discard run("cargo install --git https://github.com/nik-rev/forge forge")
else:
  if findExe("forge") == "":
    when defined(linux):
      if isNixOS() and findExe("nix") != "":
        discard run("nix-shell -p cargo rustc pkg-config openssl --run 'cargo install --git https://github.com/nik-rev/forge forge'")
      else:
        discard run("cargo install --git https://github.com/nik-rev/forge forge")
    else:
      discard run("cargo install --git https://github.com/nik-rev/forge forge")
  else:
    echo "forge already installed."

# 3. Config - OS-specific, templated
echo "[3/5] Installing config..."
if cleanMode:
  backupConfig(hdir)
createDir(hdir)
let finalConfig = buildConfig()
writeFile(hdir / "config.toml", finalConfig)
writeFile(hdir / "init.scm", InitScm)
if fileExists(hdir / "helix.scm"):
  removeFile(hdir / "helix.scm")
echo "Wrote config.toml + init.scm (terminal: ", terminalCmd(), ")"

# 4. Theme - opt-in like --obelisk
if withTheme:
  echo "[4/5] Installing astrodark theme..."
  createDir(hdir / "themes")
  writeFile(hdir / "themes/astrodark.toml", LineTheme)
  echo "Wrote themes/astrodark.toml + theme = \"astrodark\""
else:
  echo "[4/5] Skipping theme (use --theme)"

# 5. Plugins
echo "[5/5] Installing plugins..."
createDir(cdir)
for line in Plugins.splitLines():
  let url = line.strip()
  if url.len == 0 or url.startsWith("#"): continue
  if "obelisk" in url and not withObelisk:
    echo "Skipping obelisk (use --obelisk)"
    continue
  var name = url.split("/")[^1].replace(".git", "").replace(".hx", "")
  if name == "obelisk": name = "obelisk"
  let dest = cdir / name
  if dirExists(dest):
    echo "Updating ", name, "..."
    discard run("git -C " & dest.quoteShell & " pull --ff-only")
  else:
    echo "Cloning ", name, " from ", url
    discard run("git clone " & url.quoteShell & " " & dest.quoteShell)

echo ""
echo "Done! Run: hx"
echo "  Space e = forest  |  Space r = trail  |  Space m = showkeys  |  Space t = terminal (", terminalCmd(), ")"
if withObelisk:
  echo "  Space o o = obelisk open  |  Space o f = follow [[link]]"
if withTheme:
  echo "  Theme: astrodark"
