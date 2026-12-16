# LineHX - unified installer, NixOS-first base
# Build on NixOS:
#   nim c -d:release -o:LineHX-nixos install.nim
# Run:
#   ./LineHX-nixos --obelisk --theme --clean --confirm
#   ./LineHX-nixos --obelisk --theme --clean --confirm --skip-build  # Home Manager owns hx

import os, osproc, strutils, parseopt, times

const ConfigTemplate = staticRead("assets/config.toml")
const LanguagesTemplate = staticRead("assets/languages.toml")
const InitScmTemplate = staticRead("assets/init.scm")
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
LineHX installer - NixOS base, works on any system
  --obelisk           Install Obelisk.hx (Obsidian for Helix)
  --theme             Install astrodark theme (opt-in)
  --clean             Wipe ~/.config/helix and reinstall (backup first)
  --addon             Keep existing config, only add LineHX files (never overwrites)
  --kde               Use konsole instead of foot
  --gnome             Use gnome-terminal instead of foot
  --terminal=<name>   Override terminal: foot, konsole, rio, kitty, etc.
  --confirm           Skip prompts (assume yes)
  --verbose           Show full command output
  --skip-build        Skip helix-steel build (Home Manager owns hx)
  --help              Show this
NixOS:
  Home Manager user? Add helix-steel to home.packages, home-manager switch,
  then run with --skip-build.
  No Home Manager? Installer builds hx via nix-shell.
Launcher:
  Creates a normal app launcher - .desktop on Linux, .app on macOS, Start Menu shortcut on Windows.
  Launches terminal + hx in one click, no shell prompt.
Plugins (always on):
  forest (Space e), trail (Space r), showkeys (Space m), xit Git UI (Space g)
  obelisk (Space o ...) only with --obelisk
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
    else:
      echo "ERROR: unknown flag --", key
      showHelp()
      quit(1)
  of cmdArgument:
    echo "ERROR: unexpected argument: ", key
    showHelp()
    quit(1)
  of cmdEnd: discard

if cleanMode and addonMode:
  echo "ERROR: --clean and --addon are mutually exclusive. Pick one."
  echo "  --clean = wipe + reinstall (backup first)"
  echo "  --addon = keep existing config, only add missing files"
  quit(1)

if not cleanMode and not addonMode:
  cleanMode = true

proc run(cmd: string): int =
  if verbose: echo ">> ", cmd
  else: echo ">> ", cmd.split(" ")[0..min(2, cmd.split(" ").high)].join(" "), "..."
  let code = execCmd(cmd)
  if code != 0: echo "WARN: command failed (", code, "): ", cmd
  return code

proc ask(msg: string): bool =
  if confirm: return true
  stdout.write(msg & " [y/N] ")
  let ans = readLine(stdin).strip().toLowerAscii()
  return ans == "y" or ans == "yes"

proc helixDir(): string =
  when defined(windows): return getEnv("APPDATA") / "helix"
  else: return getHomeDir() / ".config" / "helix"

proc cogsDir(): string =
  when defined(windows): return getEnv("APPDATA") / "steel" / "cogs"
  else: return getHomeDir() / ".local" / "share" / "steel" / "cogs"

proc backupConfig(dir: string) =
  if dirExists(dir):
    let ts = $now().toTime().toUnix()
    let bak = dir & ".bak-" & ts
    echo "Backing up ", dir, " -> ", bak
    moveDir(dir, bak)

proc isNixOS(): bool =
  if fileExists("/etc/os-release"):
    let osRelease = readFile("/etc/os-release")
    return "ID=nixos" in osRelease or "ID_LIKE=nixos" in osRelease
  return false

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

proc terminalCmd(): string =
  if customTerminal.len > 0: return customTerminal
  when defined(windows): return "wt"
  elif defined(macosx): return "open -a Terminal"
  else:
    if useKde: return "konsole"
    if useGnome: return "gnome-terminal"
    return "foot"

proc launcherExec(): string =
  let term = terminalCmd()
  case term
  of "foot": return "foot --app-id linehx -e hx"
  of "konsole": return "konsole --separate -e hx"
  of "gnome-terminal": return "gnome-terminal -- hx"
  of "rio": return "rio -e hx"
  else: return term & " -e hx"

proc buildConfig(): string =
  var cfg = ConfigTemplate
  let themeLine = if withTheme: "theme = \"astrodark\"" else: "# theme not installed (use --theme)"
  cfg = cfg.replace("{{THEME_LINE}}", themeLine)
  cfg = cfg.replace("{{TERMINAL_CMD}}", terminalCmd())
  return cfg

proc buildInit(): string =
  var init = InitScmTemplate
  init = init.replace("{{TERMINAL_CMD}}", terminalCmd())
  if withObelisk:
    init = init.replace("{{OBELISK_REQUIRE}}", "(require \"obelisk/obelisk.scm\")")
    init = init.replace("{{OBELISK_KEYMAP}}", "(o (o \":obelisk-open\") (f \":obelisk-follow\") (n \":obelisk-new\") (d \":obelisk-daily\"))")
  else:
    init = init.replace("{{OBELISK_REQUIRE}}", ";; obelisk not installed (use --obelisk)")
    init = init.replace("{{OBELISK_KEYMAP}}", "")
  return init

proc writeFileSafe(path: string, content: string) =
  if addonMode and fileExists(path):
    echo "Addon: keeping existing ", path, " (not overwriting)"
    return
  if fileExists(path) and not cleanMode and not confirm:
    if not ask("Overwrite " & path & "?"):
      echo "Skipping ", path
      return
  writeFile(path, content)
  echo "Wrote ", path

# Helix-steel + forge via cargo xtask steel
# Same 3 commands everywhere, wrapped in nix-shell if nix exists:
#   git clone https://github.com/mattwparas/helix.git
#   cd helix
#   git switch steel-event-system
#   cargo xtask steel  <- also installs forge
proc buildHx() =
  let steelDir = "/tmp" / "helix-steel"
  if findExe("nix") != "":
    echo "Building helix-steel + forge via nix-shell..."
    let nixCmd = "nix-shell --pure -p cargo rustc pkg-config openssl libgit2 cacert git --run '" &
      "export SSL_CERT_FILE=$NIX_SSL_CERT_FILE; " &
      "export GIT_SSL_CAINFO=$NIX_SSL_CERT_FILE; " &
      "export CARGO_NET_GIT_FETCH_WITH_CLI=true; " &
      "if [ ! -d " & steelDir.quoteShell & " ]; then git clone https://github.com/mattwparas/helix.git " & steelDir.quoteShell & "; fi; " &
      "cd " & steelDir.quoteShell & "; " &
      "git fetch origin; git switch steel-event-system; git pull --ff-only origin steel-event-system; " &
      "cargo xtask steel" &
      "'"
    if run(nixCmd) != 0:
      echo "ERROR: nix-shell build failed"
      quit(1)
  else:
    echo "Building helix-steel + forge via cargo..."
    if not dirExists(steelDir):
      if run("git clone https://github.com/mattwparas/helix.git " & steelDir.quoteShell) != 0:
        echo "ERROR: git clone helix-steel failed"
        quit(1)
    let oldDir = getCurrentDir()
    setCurrentDir(steelDir)
    discard run("git fetch origin")
    if run("git switch steel-event-system") != 0:
      echo "ERROR: could not switch to steel-event-system"
      setCurrentDir(oldDir)
      quit(1)
    discard run("git pull --ff-only origin steel-event-system")
    if run("cargo xtask steel") != 0:
      echo "ERROR: cargo xtask steel failed"
      setCurrentDir(oldDir)
      quit(1)
    setCurrentDir(oldDir)

  createDir(getHomeDir() / ".local" / "bin")
  when defined(windows):
    let hxBin = steelDir / "target" / "release" / "hx.exe"
    if fileExists(hxBin):
      copyFile(hxBin, getHomeDir() / ".local" / "bin" / "hx.exe")
      echo "Copied hx.exe -> ~/.local/bin/hx.exe"
    else:
      echo "Build finished but hx.exe not found in target/release/"
  else:
    let hxBin = steelDir / "target" / "release" / "hx"
    if fileExists(hxBin):
      copyFile(hxBin, getHomeDir() / ".local" / "bin" / "hx")
      discard run("chmod +x " & (getHomeDir() / ".local" / "bin" / "hx").quoteShell)
      echo "Copied hx -> ~/.local/bin/hx"
    else:
      echo "Build finished but target/release/hx not found."
      echo "Tip: add helix-steel to home.nix and use --skip-build"

  if findExe("forge") == "":
    echo "WARN: forge not found after xtask steel. It should have been installed by xtask."
    echo "Try manually: cargo install --git https://github.com/nik-rev/forge forge"
  else:
    echo "forge found: ", findExe("forge")

# xit.hx needs forge install . + ./install.sh, not just git clone
# install.sh needs git, bash, python3, cc + forge on PATH
proc installXit(dest: string) =
  echo "Installing xit.hx (Git UI)..."
  if findExe("forge") == "":
    echo "ERROR: forge not found, can't install xit. Run without --skip-build once to let xtask install forge."
    quit(1)
  let oldDir = getCurrentDir()
  setCurrentDir(dest)
  if findExe("nix") != "":
    # NixOS / Nix: provide bash, python3, gcc + certs for forge git fetch
    let nixCmd = "nix-shell --pure -p bash python3 gcc cacert git --run '" &
      "export SSL_CERT_FILE=$NIX_SSL_CERT_FILE; " &
      "export GIT_SSL_CAINFO=$NIX_SSL_CERT_FILE; " &
      "export CARGO_NET_GIT_FETCH_WITH_CLI=true; " &
      "export PATH=$HOME/.cargo/bin:$HOME/.local/bin:$PATH; " &
      "forge install .; ./install.sh" &
      "'"
    if run(nixCmd) != 0:
      echo "WARN: xit install.sh failed inside nix-shell, trying plain..."
      discard run("forge install .")
      discard run("./install.sh")
  else:
    discard run("forge install .")
    discard run("./install.sh")
  setCurrentDir(oldDir)
  echo "xit.hx installed - Space g = :Git"

# --- main ---
echo "=== LineHX installer ==="
when defined(windows): echo "OS: Windows"
elif defined(macosx): echo "OS: macOS"
else:
  when defined(linux):
    if isNixOS(): echo "OS: NixOS"
    else: echo "OS: Linux (non-NixOS)"
  else: echo "OS: Linux"

let hdir = helixDir()
let cdir = cogsDir()
echo "Helix config: ", hdir
echo "Cogs: ", cdir
echo "Mode: ", if cleanMode: "clean" else: "addon", " | Obelisk: ", withObelisk, " | Theme: ", withTheme, " | Terminal: ", terminalCmd()

if not ask("Install LineHX?"): quit(0)

# 1. Helix-steel + forge (xtask installs both)
if not skipBuild:
  if hasHx() and findExe("forge") != "":
    echo "[1/5] hx + forge already installed, skipping build."
  elif isNixOS() and hasHomeManagerConfig() and hasHx():
    echo "[1/5] Home Manager owns hx, skipping build."
  elif isNixOS() and hasHomeManagerConfig() and not hasHx():
    echo "[1/5] Found Home Manager config but hx not found."
    echo "Recommended: add helix-steel to home.packages, home-manager switch, then --skip-build"
    if ask("Build via nix-shell anyway (for testing)?"):
      buildHx()
    else:
      echo "Skipping hx build. Continuing with config + plugins only..."
  else:
    echo "[1/5] Installing helix-steel + forge..."
    buildHx()
else:
  echo "[1/5] Skipping hx build (--skip-build)"
  if findExe("forge") == "":
    echo "WARN: --skip-build + forge not found. Helix will work, but forge plugins won't install."
    echo "Install forge: cargo install --git https://github.com/nik-rev/forge forge"
    echo "Or run without --skip-build once to let xtask install it."

# 2. HexColor-LSP - pull from repo, build from .nim (no `re` / pcre)
echo "[2/5] Installing hexcolor-lsp from NikoooGD/HexColor-LSP..."
let hexDir = getTempDir() / "HexColor-LSP"
if dirExists(hexDir):
  discard run("git -C " & hexDir.quoteShell & " pull --ff-only")
else:
  discard run("git clone https://github.com/NikoooGD/HexColor-LSP.git " & hexDir.quoteShell)
when defined(windows):
  let localAppData = getEnv("LOCALAPPDATA")
  let outExe = hexDir / "hexcolor_lsp.exe"
  let buildCode = run("nim c -d:release -o:" & outExe.quoteShell & " " & (hexDir / "hexcolor_lsp.nim").quoteShell)
  if buildCode != 0 or not fileExists(outExe):
    echo "WARN: hexcolor-lsp build failed, skipping. Helix still works, just no color squares."
  else:
    createDir(localAppData / "bin")
    copyFile(outExe, localAppData / "bin" / "hexcolor_lsp.exe")
    echo "hexcolor-lsp installed -> ", localAppData / "bin" / "hexcolor_lsp.exe"
else:
  let outBin = hexDir / "hexcolor_lsp"
  let buildCode = run("nim c -d:release -o:" & outBin.quoteShell & " " & (hexDir / "hexcolor_lsp.nim").quoteShell)
  if buildCode != 0 or not fileExists(outBin):
    echo "WARN: hexcolor-lsp build failed (code ", buildCode, "). Skipping - Helix will still work, just no color squares."
  else:
    createDir(getHomeDir() / ".local" / "bin")
    copyFile(outBin, getHomeDir() / ".local" / "bin" / "hexcolor_lsp")
    discard run("chmod +x " & (getHomeDir() / ".local" / "bin" / "hexcolor_lsp").quoteShell)
    echo "hexcolor-lsp installed -> ~/.local/bin/hexcolor_lsp"

# 3. Config + Languages + init.scm
echo "[3/5] Installing config..."
if cleanMode: backupConfig(hdir)
createDir(hdir)
let finalConfig = buildConfig()
let finalInit = buildInit()
writeFileSafe(hdir / "config.toml", finalConfig)
writeFileSafe(hdir / "languages.toml", LanguagesTemplate)
writeFileSafe(hdir / "init.scm", finalInit)
if fileExists(hdir / "helix.scm") and cleanMode:
  removeFile(hdir / "helix.scm")
echo "Config step done (terminal: ", terminalCmd(), ", mode: ", if cleanMode: "clean" else: "addon", ")"

# 3.5 Launcher - .desktop / .app / Start Menu shortcut, no Zellij
echo "[3.5/5] Installing launcher..."
when defined(windows):
  discard run("powershell -Command \"$WshShell = New-Object -comObject WScript.Shell; $S = $WshShell.CreateShortcut(\\\"$env:APPDATA\\Microsoft\\Windows\\Start Menu\\Programs\\LineHX.lnk\\\"); $S.TargetPath = \\\"wt.exe\\\"; $S.Arguments = \\\"hx\\\"; $S.Save()\"")
elif defined(macosx):
  let appDir = getHomeDir() / "Applications" / "LineHX.app" / "Contents" / "MacOS"
  createDir(appDir)
  writeFile(appDir / "LineHX",
    "#!/bin/sh\n" &
    "# LineHX launcher - open Terminal and run hx\n" &
    "osascript -e 'tell application \"Terminal\" to do script \"hx\"' -e 'tell application \"Terminal\" to activate'\n")
  discard run("chmod +x " & (appDir / "LineHX").quoteShell)
  createDir(getHomeDir() / "Applications" / "LineHX.app" / "Contents")
  writeFile(getHomeDir() / "Applications" / "LineHX.app" / "Contents" / "Info.plist",
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\">\n<dict>\n  <key>CFBundleName</key><string>LineHX</string>\n  <key>CFBundleExecutable</key><string>LineHX</string>\n  <key>CFBundleIdentifier</key><string>com.linehx.app</string>\n</dict>\n</plist>\n")
  echo "Created ~/Applications/LineHX.app (osascript wrapper, no --args)"
else:
  let appsDir = getHomeDir() / ".local" / "share" / "applications"
  createDir(appsDir)
  writeFile(appsDir / "linehx.desktop",
    "[Desktop Entry]\nType=Application\nName=LineHX\nComment=Helix, configured - your second brain\nExec=" & launcherExec() & "\nTerminal=false\nIcon=helix\nCategories=Development;TextEditor;\nStartupWMClass=linehx\n")
  discard run("update-desktop-database " & appsDir.quoteShell)
  echo "Created ~/.local/share/applications/linehx.desktop -> ", launcherExec()

# 4. Theme - opt-in, respect addon mode
if withTheme:
  echo "[4/5] Installing astrodark theme..."
  createDir(hdir / "themes")
  writeFileSafe(hdir / "themes" / "astrodark.toml", LineTheme)
else: echo "[4/5] Skipping theme (use --theme)"

# 5. Plugins - forest, trail, showkeys, xit (special), obelisk (opt-in)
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
  if name == "xit":
    if dirExists(dest):
      echo "Updating xit..."
      discard run("git -C " & dest.quoteShell & " pull --ff-only")
    else:
      echo "Cloning xit from ", url
      discard run("git clone " & url.quoteShell & " " & dest.quoteShell)
    installXit(dest)
    continue
  if dirExists(dest):
    echo "Updating ", name, "..."
    discard run("git -C " & dest.quoteShell & " pull --ff-only")
  else:
    echo "Cloning ", name, " from ", url
    discard run("git clone " & url.quoteShell & " " & dest.quoteShell)

echo ""
echo "Done! Run: hx  OR  launch LineHX from app grid / Spotlight / Start Menu"
echo "  Space e = forest  |  Space r = trail  |  Space m = showkeys  |  Space g = xit Git  |  Space t = terminal (", terminalCmd(), ")"
if withObelisk: echo "  Space o o = obelisk open  |  Space o f = follow [[link]]"
if withTheme: echo "  Theme: astrodark"
echo "  HexColor: squares for any filetype via hexcolor-lsp"
echo "  Launcher: ~/.local/share/applications/linehx.desktop (Linux) / ~/Applications/LineHX.app (macOS)"
