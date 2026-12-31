#!/usr/bin/env bash
#
# setup-dsh.sh - install DeepSeek Harness (dsh) on Arch Linux / EndeavourOS
#
# Run it as your normal user:
#   bash setup-dsh.sh
#
# What it does, in order:
#   1. Installs the system packages that are missing (nodejs, npm, bubblewrap)
#      with "sudo pacman -Syu --needed". pacman asks for confirmation itself,
#      and it is not run at all when everything is already in place.
#   2. If "npm install -g" would need root, points the npm prefix at ~/.local
#      (saved in ~/.npmrc) so that global npm packages install without sudo.
#   3. Installs @deepseek-ai/dsh from npm and checks that it starts.
#   4. Checks that the bubblewrap sandbox works on this kernel.
#
# It does not edit your shell startup files and does not change any sysctl.
# When one of those needs attention, it prints the command for you to run.
#
# Environment:
#   DSH_VERSION   version or dist-tag to install (default: latest), e.g.
#                 DSH_VERSION=0.4.0-rc.2 bash setup-dsh.sh

set -euo pipefail

readonly PKG_NAME='@deepseek-ai/dsh'
readonly PKG_SPEC="${PKG_NAME}@${DSH_VERSION:-latest}"

# Node.js range required by dsh 0.4.0-rc.2 (the "engines" field of the npm
# package, read on 2026-12-31). node_ok() implements exactly this range. If
# the release being installed asks for something else, install_dsh says so.
readonly KNOWN_NODE_RANGE='^24.22.3 || >=26.13.1'

PREFIX=''  # npm global prefix, set by setup_npm_prefix
DSH_BIN='' # installed dsh command, set by install_dsh

if [[ -t 1 ]]; then
  BOLD=$'\e[1m' RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RESET=$'\e[0m'
else
  BOLD='' RED='' GREEN='' YELLOW='' RESET=''
fi

step() { printf '\n%s==> %s%s\n' "$BOLD" "$*" "$RESET"; }
ok() { printf '  %sok%s     %s\n' "$GREEN" "$RESET" "$*"; }
note() { printf '         %s\n' "$*"; }
warn() { printf '  %swarn%s   %s\n' "$YELLOW" "$RESET" "$*" >&2; }
die() {
  printf '  %serror%s  %s\n' "$RED" "$RESET" "$*" >&2
  exit 1
}
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
  cat <<'EOF'
Usage: bash setup-dsh.sh

Installs DeepSeek Harness (dsh) on Arch Linux / EndeavourOS: the missing
system packages (nodejs, npm, bubblewrap) through pacman, a user-writable npm
prefix if one is needed, and then the @deepseek-ai/dsh npm package.

Environment:
  DSH_VERSION   version or dist-tag to install (default: latest)
EOF
}

# Succeeds if the Node.js version in $1 (for example v26.15.1) satisfies
# KNOWN_NODE_RANGE.
node_ok() {
  local v=${1#v} major minor patch
  v=${v%%[-+]*} # drop a pre-release or build suffix
  IFS=. read -r major minor patch <<<"$v"
  [[ $major =~ ^[0-9]+$ && $minor =~ ^[0-9]+$ && $patch =~ ^[0-9]+$ ]] || return 1
  if ((major == 24)); then
    ((minor > 22 || (minor == 22 && patch >= 3)))
  elif ((major == 26)); then
    ((minor > 13 || (minor == 13 && patch >= 1)))
  else
    ((major > 26))
  fi
}

install_system_packages() {
  step 'System packages'
  local -a need=()
  local node_version='' node_path owner

  if have node; then
    node_version=$(node --version 2>/dev/null || true)
    if node_ok "$node_version"; then
      ok "Node.js $node_version"
    else
      node_path=$(command -v node)
      warn "Node.js ${node_version:-(unknown version)} does not meet the dsh requirement ($KNOWN_NODE_RANGE)"
      if owner=$(pacman -Qqo "$node_path" 2>/dev/null); then
        case $owner in
          nodejs | nodejs-lts-krypton)
            note "the system upgrade below brings in a newer '$owner'"
            need+=("$owner")
            ;;
          *)
            note "it comes from the package '$owner'; pacman will ask to replace that with 'nodejs'"
            note 'answer no if other projects need this Node.js, and use nvm or fnm for dsh instead'
            need+=(nodejs)
            ;;
        esac
      else
        die "$node_path is not managed by pacman - upgrade it with your version manager (nvm, fnm, volta ...) and run this script again"
      fi
    fi
  else
    need+=(nodejs)
  fi
  have npm || need+=(npm)
  have bwrap || need+=(bubblewrap)

  if ((${#need[@]} == 0)); then
    ok 'npm and bubblewrap are installed'
    return
  fi

  have sudo || die "sudo not found - install these as root, then run this script again: ${need[*]}"
  note "running: sudo pacman -Syu --needed ${need[*]}"
  note '(-Syu also applies pending system updates; pacman asks first)'
  sudo pacman -Syu --needed "${need[@]}" || die 'pacman did not finish - fix that and run this script again'
  hash -r

  have node || die 'node is still missing after the pacman step'
  have npm || die 'npm is still missing after the pacman step'
  node_version=$(node --version) || die 'node is installed but does not run'
  node_ok "$node_version" || die "Node.js $node_version still does not meet the dsh requirement ($KNOWN_NODE_RANGE)"
  ok "Node.js $node_version"
}

setup_npm_prefix() {
  step 'npm global prefix'
  PREFIX=$(npm config get prefix) || die 'could not read the npm prefix'
  if [[ $PREFIX == "$HOME"/* ]]; then
    mkdir -p "$PREFIX"
    ok "$PREFIX (inside your home directory)"
  elif [[ -d $PREFIX && -w $PREFIX ]]; then
    ok "$PREFIX (writable)"
  else
    note "$PREFIX is not writable without sudo"
    PREFIX=$HOME/.local
    mkdir -p "$PREFIX"
    npm config set prefix "$PREFIX" || die 'could not set the npm prefix'
    ok "prefix set to $PREFIX (saved in ~/.npmrc)"
  fi
}

install_dsh() {
  step "Installing $PKG_SPEC"
  local required version
  required=$(npm view "$PKG_SPEC" engines.node 2>/dev/null || true)
  if [[ -n $required && $required != "$KNOWN_NODE_RANGE" ]]; then
    warn "this release asks for Node.js '$required', which this script cannot check"
    note "(it only knows '$KNOWN_NODE_RANGE'); if npm prints EBADENGINE below, upgrade Node.js"
  fi

  npm install -g "$PKG_SPEC" || die 'npm install failed - see the npm output above'

  DSH_BIN=$PREFIX/bin/dsh
  [[ -x $DSH_BIN ]] || die "npm finished, but $DSH_BIN is missing"
  version=$("$DSH_BIN" --version 2>&1) || die "dsh is installed, but '$DSH_BIN --version' failed: $version"
  ok "dsh --version: ${version%%$'\n'*}"
  note "installed as $DSH_BIN"
}

check_sandbox() {
  step 'Sandbox'
  local err
  if ! have bwrap; then
    warn 'bubblewrap (bwrap) is not installed - install it with: sudo pacman -S bubblewrap'
  elif err=$(bwrap --ro-bind / / /usr/bin/true 2>&1); then
    ok 'bubblewrap can create a sandbox on this kernel'
  else
    warn 'bubblewrap is installed but cannot create a sandbox here:'
    note "${err:-(no error message)}"
    note 'unprivileged user namespaces are probably disabled (the default on linux-hardened)'
    note 'check with: sysctl kernel.unprivileged_userns_clone user.max_user_namespaces'
  fi

  if [[ -r /sys/kernel/security/lsm ]]; then
    if grep -qw landlock /sys/kernel/security/lsm; then
      ok 'Landlock, the other sandbox backend dsh can use on Linux, is enabled'
    else
      warn 'Landlock, the other sandbox backend dsh can use on Linux, is not enabled'
    fi
  fi
}

print_next_steps() {
  step 'Done'
  local run=dsh shell=${SHELL:-bash}
  case ":$PATH:" in
    *":$PREFIX/bin:"*) ;;
    *)
      run=$DSH_BIN
      warn "$PREFIX/bin is not in your PATH, so the plain 'dsh' command is not found yet"
      note 'to add it, run this and then open a new terminal:'
      case ${shell##*/} in
        fish) note "  fish_add_path $PREFIX/bin" ;;
        zsh) note "  echo 'export PATH=\"$PREFIX/bin:\$PATH\"' >> ~/.zshrc" ;;
        *) note "  echo 'export PATH=\"$PREFIX/bin:\$PATH\"' >> ~/.bashrc" ;;
      esac
      ;;
  esac

  cat <<EOF

  Start the web UI:    $run web
  It serves on:        http://127.0.0.1:3080 (opened in your browser for you)
  Add your API key:    Settings > Models, in the web UI
  Update dsh later:    npm install -g $PKG_NAME@latest
  Plugins (optional):  "dsh plugin" needs pnpm (sudo pacman -S pnpm)

  dsh is a developer preview and runs model-written commands on this machine.
  Keep the port local, and read the project's SAFETY.md before real use.
EOF
}

main() {
  case ${1:-} in
    '') ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac

  ((EUID != 0)) || die 'run this as your normal user, not as root (it calls sudo itself when needed)'
  have pacman || die 'pacman not found - this script is for Arch Linux / EndeavourOS'

  install_system_packages
  setup_npm_prefix
  install_dsh
  check_sandbox
  print_next_steps
}

main "$@"
