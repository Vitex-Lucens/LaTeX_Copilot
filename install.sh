#!/usr/bin/env bash
# Latex-Copilot installer for macOS and Linux (Ubuntu/Debian, other distributions, and WSL on Windows).
#
#   curl -fsSL https://raw.githubusercontent.com/Vitex-Lucens/LaTeX_Copilot/main/install.sh | bash
#   ./install.sh               from a copy of the repository (git clone or zip)
#   ./install.sh --uninstall   remove the app (Python, TeX, Ghostscript and Claude Code stay installed)
#
# It asks which AI you'll use and, if there's no TeX, which TeX you'd like, then installs whatever is missing
# (Python 3.10+, TeX, Ghostscript, Claude Code for Claude), asking before each step. It needs no Homebrew: on a
# Mac, Python comes from python.org and TeX from MacTeX's makers, or Tectonic for a small, password-free TeX.
# Then it installs the app itself: into ~/.local/share/latex-copilot, with a `latex-copilot` command in
# ~/.local/bin and an app icon (macOS: ~/Applications; Linux: the applications menu) that asks for the project
# folder and opens the browser, no terminal needed. At the end it offers to start the app. Run it again at any
# time to update. The app needs no admin rights; installing Python, TeX and Ghostscript asks for your password.
#
# Settings (environment variables):
#   LATEX_COPILOT_YES=1            answer yes to every question (and take the suggested choices)
#   LATEX_COPILOT_AI=claude|other  the AI: Claude (installs Claude Code) or another (connected in the app)
#   LATEX_COPILOT_TEX=quick|full|none   the TeX to install: Tectonic, the full one (MacTeX, TeX Live), or none
#   LATEX_COPILOT_SKIP_PREREQS=1   install only the app
#   LATEX_COPILOT_NO_CLAUDE=1      don't offer to install Claude Code (the same as LATEX_COPILOT_AI=other)
#   LATEX_COPILOT_REF=<branch|tag> the version to download (default: main)
#   LATEX_COPILOT_SOURCE=<folder or .tar.gz URL>   install from there instead of GitHub
set -euo pipefail

REPO="Vitex-Lucens/LaTeX_Copilot"
REF="${LATEX_COPILOT_REF:-main}"
PREFIX="${LATEX_COPILOT_HOME:-$HOME/.local/share/latex-copilot}"
BIN_DIR="${LATEX_COPILOT_BIN:-$HOME/.local/bin}"
LAUNCHER="$BIN_DIR/latex-copilot"
ORIG_PATH="$PATH"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
note() { printf '  %s\n' "$*"; }
warn() { printf '\033[33m%s\033[0m\n' "$*"; }
fail() { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# Questions go to the terminal, so they also work when this script is piped into bash.
can_ask() { (true </dev/tty) 2>/dev/null; }
ask() {
  [ "${LATEX_COPILOT_YES:-}" = 1 ] && return 0
  if ! can_ask; then
    note "(No terminal to ask in, so skipping this. Set LATEX_COPILOT_YES=1 to install without asking.)"
    return 1
  fi
  local answer=""
  printf '%s [Y/n] ' "$1" >/dev/tty
  read -r answer </dev/tty || answer=n
  case "$answer" in [nN]*) return 1 ;; *) return 0 ;; esac
}

if [ "${1:-}" = "--uninstall" ]; then
  rm -rf "$PREFIX" "$HOME/Applications/Latex-Copilot.app"
  rm -f "$LAUNCHER" "$HOME/.local/share/applications/latex-copilot.desktop" \
        "$HOME/.local/share/icons/hicolor/256x256/apps/latex-copilot.png"
  echo "latex-copilot removed. (Its logs and deleted-file backups are in ~/.cache/latex-copilot if you want those gone too."
  echo "Tectonic, if this installed it, is ~/.local/bin/tectonic, with its downloads in its own cache folder.)"
  exit 0
fi

case "$(uname -s)" in
  Darwin) PLATFORM=mac ;;
  Linux) PLATFORM=linux ;;
  *) fail "This installer is for macOS and Linux. On Windows, use install.ps1 (see the README)." ;;
esac
WSL=""
if [ "$PLATFORM" = linux ] && grep -qi microsoft /proc/version 2>/dev/null; then WSL=1; fi
if [ "$PLATFORM" = mac ] && [ -d /Library/TeX/texbin ]; then export PATH="/Library/TeX/texbin:$PATH"; fi
export PATH="$BIN_DIR:$HOME/.local/bin:$PATH"

if [ "$PLATFORM" = mac ]; then bold "Latex-Copilot installer (macOS)"; else bold "Latex-Copilot installer (Linux${WSL:+ on WSL})"; fi
if [ "${LATEX_COPILOT_SKIP_PREREQS:-}" != 1 ] && [ "${LATEX_COPILOT_YES:-}" != 1 ] && can_ask; then
  note "This sets up Latex-Copilot and what it needs. It asks a few questions: press Enter to take the"
  note "suggested answer. It takes a few minutes (longer if you choose the full TeX)."
fi

# ------------------------------------------------------------------------- the app's files
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
HERE=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; fi
if [ -n "${LATEX_COPILOT_SOURCE:-}" ] && [ -d "$LATEX_COPILOT_SOURCE" ]; then
  SRC="$(cd "$LATEX_COPILOT_SOURCE" && pwd)"
elif [ -n "$HERE" ] && [ -f "$HERE/latex_copilot/app.py" ]; then
  SRC="$HERE"
else
  URL="${LATEX_COPILOT_SOURCE:-https://github.com/$REPO/archive/$REF.tar.gz}"
  bold "Downloading Latex-Copilot…"
  if ! curl -fsSL "$URL" | tar -xz -C "$TMP"; then
    fail "Couldn't download $URL. Check your internet connection. (If the repository is private: git clone git@github.com:$REPO.git, then run ./install.sh in that folder.)"
  fi
  APP="$(find "$TMP" -path '*/latex_copilot/app.py' | head -n 1)"
  [ -n "$APP" ] || fail "The download doesn't contain the app."
  SRC="$(dirname "$(dirname "$APP")")"
fi

# ------------------------------------------------------------------------- what it needs
# Nothing here needs Homebrew or Apple's developer tools. What's downloaded is checked before it runs: Tectonic
# against its published SHA-256, the macOS packages (Python, MacTeX, Ghostscript) against their makers' signatures.
TECTONIC_VERSION="0.17.0"
PYTHON_VERSION="3.13.14"      # python.org's installer, for Macs without Python 3.10 or newer
PSF="Developer ID Installer: Python Software Foundation (BMM5U3QVKW)"
MACTEX="Developer ID Installer: Richard Koch (RBGCY5RJWM)"    # MacTeX, and the Ghostscript it includes
PY=""
find_python() {
  PY=""
  local cand exe
  for cand in python3.13 python3.12 python3.11 python3.10 python3 /opt/homebrew/bin/python3 /usr/local/bin/python3 \
              /Library/Frameworks/Python.framework/Versions/Current/bin/python3; do
    exe="$(command -v "$cand" 2>/dev/null)" || continue
    # A Mac without Apple's developer tools has a stand-in /usr/bin/python3 that only offers to install them.
    if [ "$PLATFORM" = mac ] && [ "$exe" = /usr/bin/python3 ] && ! xcode-select -p >/dev/null 2>&1; then continue; fi
    if "$exe" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null; then
      PY="$exe"
      return 0
    fi
  done
  return 1
}

tex_ok() { have latexmk && have synctex && have kpsewhich && kpsewhich tikz.sty >/dev/null 2>&1; }
claude_found() { have claude || [ -x "$HOME/.local/bin/claude" ]; }
load_brew() {      # use Homebrew if it's there (it's never installed for this)
  have brew && return 0
  local b
  for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
    if [ -x "$b" ]; then eval "$("$b" shellenv)"; return 0; fi
  done
  return 1
}

# A numbered question: CHOICE becomes the number picked, the default with LATEX_COPILOT_YES=1, or "" with nobody to ask.
CHOICE=""
choose() {
  local question="$1" def="$2" answer="" i=1 option
  shift 2
  if [ "${LATEX_COPILOT_YES:-}" = 1 ]; then CHOICE="$def"; return 0; fi
  if ! can_ask; then CHOICE=""; return 0; fi
  printf '\n\033[1m%s\033[0m\n' "$question" >/dev/tty
  for option in "$@"; do printf '  %s  %s\n' "$i" "$option" >/dev/tty; i=$((i + 1)); done
  while :; do
    printf 'Type a number and press Enter [%s]: ' "$def" >/dev/tty
    read -r answer </dev/tty || answer=""
    answer="$(printf '%s' "$answer" | tr -d '[:space:]')"
    [ -n "$answer" ] || answer="$def"
    case "$answer" in
      *[!0-9]*) ;;
      *) if [ "$answer" -ge 1 ] && [ "$answer" -le $# ]; then CHOICE="$answer"; return 0; fi ;;
    esac
  done
}

# Which AI: Claude needs Claude Code; any other is connected in the app, with nothing to install.
AI="${LATEX_COPILOT_AI:-}"
if [ "${LATEX_COPILOT_NO_CLAUDE:-}" = 1 ]; then AI=other; fi
ask_ai() {
  [ -n "$AI" ] && return 0
  if claude_found; then AI=claude; return 0; fi
  choose "Which AI will you use in Latex-Copilot?" 1 \
    "Claude, with your Claude account (Pro, Max, Team or Enterprise)" \
    "Another one: ChatGPT, Gemini, Mistral, DeepSeek, OpenRouter, or a model on this computer. You connect it in Latex-Copilot."
  case "$CHOICE" in 1) AI=claude ;; 2) AI=other ;; *) AI="" ;; esac
}

# Which TeX, if there's none: Tectonic (small, no password) or the full distribution.
TEX="${LATEX_COPILOT_TEX:-}"     # quick, full or none
ask_tex() {
  [ -n "$TEX" ] && return 0
  if have latexmk || have tectonic; then TEX=have; return 0; fi
  local full="Full: TeX Live, the standard TeX. About 1 GB, and it asks for your password."
  if [ "$PLATFORM" = mac ]; then
    full="Full: MacTeX, the standard TeX for Macs. A 6 GB download (20 to 60 minutes); it asks for your password, and also lets you import PDFs."
  fi
  choose "Latex-Copilot needs TeX, which turns LaTeX into PDF. Which would you like?" 1 \
    "Quick: Tectonic. About 30 MB, ready in a minute, no password. It downloads what each document needs the first time it compiles." \
    "$full" \
    "Neither for now"
  case "$CHOICE" in 1) TEX=quick ;; 2) TEX=full ;; *) TEX=none ;; esac
}

sha256_of() { if have sha256sum; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

install_tectonic() {
  local target sum
  case "$(uname -s)/$(uname -m)" in
    Darwin/arm64) target=aarch64-apple-darwin sum=a3f1cac7c5678f01661a92212f58480ae3b0634115d880dbc59e2953ded45667 ;;
    Darwin/x86_64) target=x86_64-apple-darwin sum=7c90ef5b6ddb1eb1937e4337add5237b79338e4b9676459fa91187d24d6cdf80 ;;
    Linux/x86_64) target=x86_64-unknown-linux-musl sum=8533d07f9ccbd7a65824b9e0459041bca34af1eb33daba48f59215593753a3b7 ;;
    Linux/aarch64 | Linux/arm64) target=aarch64-unknown-linux-musl sum=b10954a95404f3ab2328d2fa59a5ebab8e657f893fab096f98be8db7c0c979b8 ;;
    Linux/armv7l) target=arm-unknown-linux-musleabihf sum=882f5213599931992dfb9f7e1157d3015fd9abd505c68c693b3d6dc20967f7eb ;;
    *) warn "Tectonic has no version for this computer ($(uname -m)). Run this again and choose Full."; return 1 ;;
  esac
  local file="$TMP/tectonic.tar.gz"
  bold "Downloading Tectonic $TECTONIC_VERSION (about 25 MB)…"
  if ! curl -fsSL -o "$file" "https://github.com/tectonic-typesetting/tectonic/releases/download/tectonic%40$TECTONIC_VERSION/tectonic-$TECTONIC_VERSION-$target.tar.gz"; then
    warn "Couldn't download Tectonic. Check your internet connection and run this again."
    return 1
  fi
  if [ "$(sha256_of "$file")" != "$sum" ]; then
    warn "The Tectonic download isn't the published one (its checksum differs), so it wasn't installed."
    return 1
  fi
  mkdir -p "$TMP/tectonic" "$BIN_DIR"
  tar -xzf "$file" -C "$TMP/tectonic"
  mv -f "$TMP/tectonic/tectonic" "$BIN_DIR/tectonic"
  chmod +x "$BIN_DIR/tectonic"
  if "$BIN_DIR/tectonic" --version >/dev/null 2>&1; then
    note "Tectonic installed: $BIN_DIR/tectonic"
  else
    warn "Tectonic doesn't run on this computer. Run this again and choose Full."
    rm -f "$BIN_DIR/tectonic"
    return 1
  fi
}

# macOS packages: downloaded first, then installed together, so the password is asked for once.
MAC_PKGS=()
fetch_pkg() {     # fetch_pkg URL NAME SIGNER
  local file
  file="$TMP/$(printf '%s' "$2" | tr -cd 'A-Za-z0-9').pkg"
  bold "Downloading $2…"
  if ! curl -fL# -o "$file" "$1"; then
    warn "Couldn't download $2. Check your internet connection and run this again."
    return 1
  fi
  local check
  check="$(pkgutil --check-signature "$file" 2>&1)" || true
  if ! printf '%s' "$check" | grep -q "signed by a developer certificate issued by Apple" \
     || ! printf '%s' "$check" | grep -qF "$3"; then
    rm -f "$file"
    warn "The $2 download isn't signed by its maker, so it wasn't installed."
    return 1
  fi
  MAC_PKGS+=("$file|$2")
}
install_pkgs() {
  [ ${#MAC_PKGS[@]} -eq 0 ] && return 0
  echo
  bold "Installing $(printf '%s\n' "${MAC_PKGS[@]}" | cut -d'|' -f2 | paste -sd, - | sed 's/,/, /g')."
  note "Your Mac asks for your password: the one you log in with. It doesn't show as you type; press Return after it."
  local entry
  for entry in "${MAC_PKGS[@]}"; do
    note "Installing ${entry#*|}…"
    sudo installer -pkg "${entry%%|*}" -target / >/dev/null || warn "${entry#*|} didn't install."
    rm -f "${entry%%|*}"
  done
  MAC_PKGS=()
}

prereqs_mac() {
  find_python || true
  if [ -z "$PY" ]; then
    if load_brew; then
      if ask "Python 3.10 or newer is needed. Install it with Homebrew?"; then brew install python || warn "Homebrew couldn't install Python."; fi
    elif ask "Python 3.10 or newer is needed. Install Python $PYTHON_VERSION from python.org? It asks for your password."; then
      fetch_pkg "https://www.python.org/ftp/python/$PYTHON_VERSION/python-$PYTHON_VERSION-macos11.pkg" "Python $PYTHON_VERSION" "$PSF" || true
    fi
  fi
  case "$TEX" in
    quick) install_tectonic || true ;;
    full) fetch_pkg "https://mirror.ctan.org/systems/mac/mactex/MacTeX.pkg" "MacTeX" "$MACTEX" || true ;;
  esac
  if ! have gs && [ "$TEX" != full ]; then
    note "Ghostscript lets Latex-Copilot rebuild a PDF as LaTeX (Import a PDF)."
    if load_brew; then
      if ask "Install Ghostscript with Homebrew?"; then brew install ghostscript || warn "Homebrew couldn't install Ghostscript."; fi
    elif ask "Install Ghostscript (45 MB, from MacTeX's makers)? It asks for your password."; then
      fetch_pkg "https://mirror.ctan.org/systems/mac/mactex/Ghostscript.pkg" "Ghostscript" "$MACTEX" || true
    fi
  fi
  install_pkgs
  export PATH="/Library/TeX/texbin:/usr/local/bin:$PATH"
  # python.org's Python brings its own list of trusted certificates: set it up, or HTTPS (an online AI) fails.
  local certs="/Applications/Python ${PYTHON_VERSION%.*}/Install Certificates.command"
  if [ -z "$PY" ] && [ -x "$certs" ]; then "$certs" >/dev/null 2>&1 || warn "Couldn't set up Python's certificates."; fi
  find_python || true
}

prereqs_linux() {
  find_python || true
  local pkgs=()
  [ -n "$PY" ] || pkgs+=(python3)
  if [ "$TEX" = full ] || { [ "$TEX" = have ] && have latexmk && ! { tex_ok && kpsewhich tcolorbox.sty >/dev/null 2>&1; }; }; then
    pkgs+=(texlive-latex-extra texlive-fonts-recommended tex-gyre lmodern latexmk)
  fi
  have gs || pkgs+=(ghostscript)
  have curl || pkgs+=(curl)
  # the app icon's folder dialog, on a desktop that lacks one
  if [ -z "$WSL" ] && [ -n "${XDG_CURRENT_DESKTOP:-}${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && ! have zenity && ! have kdialog; then
    pkgs+=(zenity)
  fi
  if [ "$TEX" = quick ] && have curl; then install_tectonic || true; fi
  if [ ${#pkgs[@]} -gt 0 ]; then
    if have apt-get; then
      echo
      bold "Missing: ${pkgs[*]}"
      case " ${pkgs[*]} " in *" ghostscript "*) note "(Ghostscript lets Latex-Copilot rebuild a PDF as LaTeX.)" ;; esac
      case " ${pkgs[*]} " in *" texlive-latex-extra "*) note "(TeX is a large download, about 1 GB.)" ;; esac
      note "They install with: sudo apt-get install ${pkgs[*]}"
      if ask "Install them now? It asks for your password (it doesn't show as you type)."; then
        sudo apt-get update
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${pkgs[@]}"
      fi
    else
      warn "Install these with your package manager: ${pkgs[*]}"
      note "Fedora: sudo dnf install python3 latexmk texlive-scheme-medium ghostscript"
      note "Arch:   sudo pacman -S python texlive-latexextra texlive-fontsrecommended texlive-binextra ghostscript"
    fi
  fi
  if [ "$TEX" = quick ] && ! have tectonic && have curl; then install_tectonic || true; fi
  find_python || true
}

prereq_claude() {
  if claude_found || [ "$AI" != claude ]; then return 0; fi
  note "Claude Code is Anthropic's free program that connects Latex-Copilot to your Claude account."
  if ask "Install Claude Code with Anthropic's official installer?"; then
    curl -fsSL https://claude.ai/install.sh | bash || warn "Claude Code didn't install. Latex-Copilot can install it later."
  fi
}

# Sign in to Claude now, while there's a terminal (Latex-Copilot can also do it later from its chat panel).
claude_signin() {
  local c=""
  if have claude; then c="claude"; elif [ -x "$HOME/.local/bin/claude" ]; then c="$HOME/.local/bin/claude"; else return 0; fi
  "$c" auth status >/dev/null 2>&1 && return 0
  if [ "${CI:-}" = true ] || ! can_ask; then return 0; fi
  echo
  note "Latex-Copilot uses your Claude account (Pro, Max, Team or Enterprise)."
  if ask "Sign in to Claude now? It opens your browser."; then
    "$c" auth login </dev/tty || warn "Sign-in didn't finish. You can sign in later from Latex-Copilot's chat panel."
  fi
}

if [ "${LATEX_COPILOT_SKIP_PREREQS:-}" != 1 ]; then
  ask_ai
  ask_tex
  echo
  bold "Getting what Latex-Copilot needs…"
  if [ "$PLATFORM" = mac ]; then prereqs_mac; else prereqs_linux; fi
  prereq_claude
fi
claude_signin
find_python || true
if [ -z "$PY" ]; then
  if [ "$PLATFORM" = mac ]; then
    fail "Python 3.10 or newer is needed. Run this installer again and let it install Python, or get it from python.org."
  fi
  fail "Python 3.10 or newer is needed: sudo apt install python3 (on Ubuntu 20.04, python3.10 from the deadsnakes PPA)."
fi

# ------------------------------------------------------------------------- the app icon
# Start Latex-Copilot without a terminal: from ~/Applications (macOS: Launchpad, Spotlight) or the applications
# menu (Linux). It asks for the project folder with the system's folder dialog, then opens the browser.
as_text() { printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'; }     # for an AppleScript string
desktop_app() {
  if [ "$PLATFORM" = mac ]; then
    local apps="$HOME/Applications" app="$HOME/Applications/Latex-Copilot.app" script
    script="$(mktemp -t latex-copilot).applescript"
    cat > "$script" <<APPLESCRIPT
on run
	set launcher to "$(as_text "$LAUNCHER")"
	set prompt to "Choose the folder for your LaTeX project. To start a new project, make a New Folder."
	set startAt to ""
	try
		set startAt to do shell script quoted form of launcher & " --last-folder"
	end try
	try
		if startAt is "" then
			set chosen to choose folder with prompt prompt
		else
			set chosen to choose folder with prompt prompt default location (POSIX file startAt as alias)
		end if
	on error number -128
		return
	end try
	do shell script quoted form of launcher & " --launch " & quoted form of (POSIX path of chosen) & " > /dev/null 2>&1 &"
end run
APPLESCRIPT
    mkdir -p "$apps"
    rm -rf "$app"
    if osacompile -o "$app" "$script" >/dev/null 2>&1; then
      cp "$PREFIX/latex_copilot/static/icon.icns" "$app/Contents/Resources/applet.icns"
      plutil -replace CFBundleName -string "Latex-Copilot" "$app/Contents/Info.plist" 2>/dev/null || true
      plutil -replace CFBundleIdentifier -string "org.vitexlucens.latex-copilot" "$app/Contents/Info.plist" 2>/dev/null || true
      codesign --force --deep --sign - "$app" >/dev/null 2>&1 || true     # re-sign after the new icon
      touch "$app"
      note "app icon: ~/Applications/Latex-Copilot.app (also in Launchpad and Spotlight)"
    else
      warn "Couldn't make the Latex-Copilot app in ~/Applications; the latex-copilot command works all the same."
    fi
    rm -f "$script"
  elif [ -z "$WSL" ]; then
    local apps="$HOME/.local/share/applications" icons="$HOME/.local/share/icons/hicolor/256x256/apps"
    mkdir -p "$apps" "$icons"
    cp "$PREFIX/latex_copilot/static/app-icon.png" "$icons/latex-copilot.png"
    cat > "$apps/latex-copilot.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Latex-Copilot
Comment=LaTeX editor with Claude built in
Exec="$LAUNCHER" --launch
Icon=latex-copilot
Terminal=false
Categories=Office;Publishing;
Keywords=LaTeX;TeX;PDF;Claude;
StartupNotify=false
DESKTOP
    update-desktop-database "$apps" >/dev/null 2>&1 || true
    gtk-update-icon-cache -q -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
    note "app icon: Latex-Copilot, in your applications menu"
  fi
}

# ------------------------------------------------------------------------- the app
bold "Installing Latex-Copilot…"
mkdir -p "$BIN_DIR"
rm -rf "$PREFIX.new"
mkdir -p "$PREFIX.new"
cp -R "$SRC/latex_copilot" "$PREFIX.new/"
for f in README.md LICENSE THIRD_PARTY_NOTICES.md install.sh; do
  if [ -f "$SRC/$f" ]; then cp "$SRC/$f" "$PREFIX.new/"; fi
done
find "$PREFIX.new" -name '__pycache__' -type d -prune -exec rm -rf {} +
rm -rf "$PREFIX"
mv "$PREFIX.new" "$PREFIX"

cat > "$LAUNCHER" <<EOF
#!/bin/sh
# Latex-Copilot launcher (created by install.sh)
PYTHONPATH="$PREFIX\${PYTHONPATH:+:\$PYTHONPATH}" exec "$PY" -X utf8 -m latex_copilot "\$@"
EOF
chmod +x "$LAUNCHER"
# Latex-Copilot used to be called tex-annotator: remove that version (its logs and deleted-file backups stay).
if [ -d "$HOME/.local/share/tex-annotator" ] || [ -f "$BIN_DIR/tex-annotator" ]; then
  rm -rf "$HOME/.local/share/tex-annotator"
  rm -f "$BIN_DIR/tex-annotator"
  note "Removed the previous version (tex-annotator). Its logs and deleted-file backups are still in ~/.cache/tex-annotator."
fi
note "app:     $PREFIX"
note "command: $LAUNCHER  (using $PY)"
desktop_app
echo

# ~/.local/bin on PATH for new terminals (Claude Code's installer puts `claude` there too)
case ":$ORIG_PATH:" in
  *":$BIN_DIR:"*) ;;
  *)
    if ! grep -qs "$BIN_DIR" "$HOME/.profile" "$HOME/.bashrc" "$HOME/.bash_profile" "$HOME/.zshrc"; then
      case "${SHELL:-}" in
        */zsh) RC="$HOME/.zshrc" ;;
        */bash) if [ "$PLATFORM" = mac ]; then RC="$HOME/.bash_profile"; else RC="$HOME/.bashrc"; fi ;;
        *) RC="$HOME/.profile" ;;
      esac
      LINE="export PATH=\"$BIN_DIR:\$PATH\""
      if ask "Add $BIN_DIR to your PATH in $RC, so the latex-copilot command works in new terminals?"; then
        printf '\n# Added by the Latex-Copilot installer\n%s\n' "$LINE" >> "$RC"
        note "Added. Open a new terminal before using Latex-Copilot."
      else
        note "Add this line to $RC yourself: $LINE"
      fi
      echo
    fi
    ;;
esac

bold "Checking the setup…"
CHECK=0
"$LAUNCHER" --check || CHECK=$?
echo
if [ "$PLATFORM" = mac ]; then
  bold "Done. Next time, start Latex-Copilot from Launchpad or Spotlight; it asks which folder to work in."
elif [ -z "$WSL" ]; then
  bold "Done. Next time, start Latex-Copilot from your applications menu; it asks which folder to work in."
else
  bold "Done."
fi
note "Or in a new terminal:  cd path/to/your/latex/project && latex-copilot"
note "To rebuild a PDF as LaTeX:   latex-copilot path/to/file.pdf"
if [ "$CHECK" != 0 ]; then
  note "Something above is still missing. Run this installer again, or install it yourself (see the README)."
fi

# Start it now, the way the app icon does (not on CI, and not without a desktop to show its folder window on).
if [ "${CI:-}" != true ] && can_ask && [ -z "$WSL" ] && { [ "$PLATFORM" = mac ] || [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; }; then
  echo
  if ask "Start Latex-Copilot now?"; then
    if [ "$PLATFORM" = mac ] && [ -d "$HOME/Applications/Latex-Copilot.app" ]; then
      open "$HOME/Applications/Latex-Copilot.app"
    else
      (cd "$HOME" && nohup "$LAUNCHER" --launch >/dev/null 2>&1 </dev/null &)
    fi
    note "It asks which folder to work in (or make a new one there), then opens in your browser,"
    note "where it asks which AI to use if none is set up yet. You can close this window."
  fi
fi
