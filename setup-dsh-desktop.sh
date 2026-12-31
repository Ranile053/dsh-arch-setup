#!/usr/bin/env bash
#
# setup-dsh-desktop.sh - install the DeepSeek Harness desktop app (DSH Desktop)
# on Arch Linux / EndeavourOS
#
# Run it as your normal user:
#   bash setup-dsh-desktop.sh
#
# What it does, in order:
#   1. Installs the system packages that are missing (fuse3, desktop-file-utils,
#      bubblewrap, curl) with "sudo pacman -Syu --needed". pacman asks for
#      confirmation itself, and it is not run at all when nothing is missing.
#   2. Reads DeepSeek's update feed to learn the current version of the chosen
#      channel, where to download it and its SHA-512 checksum.
#   3. Downloads the AppImage next to its final place, checks the checksum, and
#      only then moves it to ~/Applications/dsh-desktop.AppImage.
#   4. Checks that bubblewrap can create a sandbox on this kernel.
#
# It does not start the app and does not edit any settings file.
#
# Environment:
#   DSH_CHANNEL    release channel: stable (default) or develop (alpha builds)
#   DSH_APPIMAGE   where to put the AppImage
#                  (default: ~/Applications/dsh-desktop.AppImage)

set -euo pipefail

readonly CHANNEL=${DSH_CHANNEL:-stable}
readonly FEED_URL="https://download.deepseek.com/dsh-desk/feeds/linux-x64/${CHANNEL}-linux.yml"

TARGET=${DSH_APPIMAGE:-$HOME/Applications/dsh-desktop.AppImage}
FEED=''       # text of the update feed, set by read_feed
VERSION=''    # version named in the feed
URL=''        # download address named in the feed
SHA512_HEX='' # checksum named in the feed, as hex
TMP_FILE=''   # download in progress, removed when the script exits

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

cleanup() {
  if [[ -n $TMP_FILE ]]; then rm -f -- "$TMP_FILE"; fi
}

usage() {
  cat <<'EOF'
Usage: bash setup-dsh-desktop.sh

Installs the DeepSeek Harness desktop app (DSH Desktop) on Arch Linux /
EndeavourOS: the missing system packages through pacman, then the official
AppImage from download.deepseek.com, checked against the SHA-512 checksum in
DeepSeek's update feed.

Environment:
  DSH_CHANNEL    release channel: stable (default) or develop (alpha builds)
  DSH_APPIMAGE   where to put the AppImage
                 (default: ~/Applications/dsh-desktop.AppImage)
EOF
}

install_system_packages() {
  step 'System packages'
  local -a need=()
  have fusermount3 || have fusermount || need+=(fuse3)
  have update-desktop-database || need+=(desktop-file-utils)
  have bwrap || need+=(bubblewrap)
  have curl || need+=(curl)

  if ((${#need[@]} == 0)); then
    ok 'fuse, desktop-file-utils, bubblewrap and curl are installed'
  else
    have sudo || die "sudo not found - install these as root, then run this script again: ${need[*]}"
    note "running: sudo pacman -Syu --needed ${need[*]}"
    note '(-Syu also applies pending system updates; pacman asks first)'
    sudo pacman -Syu --needed "${need[@]}" || die 'pacman did not finish - fix that and run this script again'
    hash -r
    have curl || die 'curl is still missing after the pacman step'
    ok "installed: ${need[*]}"
  fi

  if ! have kdialog && ! have zenity; then
    note 'optional: kdialog (KDE) or zenity gives the app a native folder picker;'
    note 'without one it lists folders in its own window'
  fi
}

# Prints the value of a top-level key of the update feed in $FEED. It reads
# "key: value" and the folded form, "key: >-" with the value on the next line.
feed_value() {
  local key=$1 line next=''
  while IFS= read -r line; do
    line=${line%$'\r'}
    if [[ -n $next ]]; then
      line=${line#"${line%%[![:space:]]*}"}
      printf '%s\n' "$line"
      return 0
    fi
    case $line in
      "$key: >-" | "$key: >") next=1 ;;
      "$key: "*)
        line=${line#"$key: "}
        line=${line#[\"\']}
        line=${line%[\"\']}
        printf '%s\n' "$line"
        return 0
        ;;
    esac
  done <<<"$FEED"
  return 1
}

read_feed() {
  step "Update feed ($CHANNEL channel)"
  local path sha512
  FEED=$(curl -fsSL --proto '=https' --max-time 60 "$FEED_URL") || die "could not read $FEED_URL"
  VERSION=$(feed_value version) || die 'the update feed has no "version" entry'
  path=$(feed_value path) || die 'the update feed has no "path" entry'
  sha512=$(feed_value sha512) || die 'the update feed has no "sha512" entry'

  case $path in
    https://*) URL=$path ;;
    *://*) die "the update feed names a download that is not https: $path" ;;
    *) URL=${FEED_URL%/*}/$path ;;
  esac

  # The feed gives the checksum as base64; sha512sum prints hex.
  SHA512_HEX=$(printf '%s' "$sha512" | base64 -d 2>/dev/null | od -An -v -tx1 | tr -d ' \n') || SHA512_HEX=''
  [[ $SHA512_HEX =~ ^[0-9a-f]{128}$ ]] || die 'the update feed has no usable SHA-512 checksum'

  ok "version $VERSION"
  note "$URL"
}

# Prints the SHA-512 checksum of the file $1 as hex.
sha512_of() {
  local out
  out=$(sha512sum <"$1") || return 1
  printf '%s\n' "${out%% *}"
}

# Succeeds if a running process was started from the AppImage $1. The AppImage
# runtime puts the file's resolved path into APPIMAGE for everything it starts.
app_is_running() {
  local real
  real=$(realpath -e -- "$1" 2>/dev/null) || return 1
  grep -qzxF -- "APPIMAGE=$real" /proc/[0-9]*/environ 2>/dev/null
}

install_appimage() {
  step 'DSH Desktop AppImage'
  local dir actual
  [[ $TARGET == /* ]] || TARGET=$PWD/$TARGET
  dir=${TARGET%/*}
  [[ -n $dir ]] || dir=/
  [[ ! -d $TARGET ]] || die "$TARGET is a directory - set DSH_APPIMAGE to a file path"
  mkdir -p -- "$dir" || die "could not create $dir"

  if [[ -e $TARGET ]]; then
    actual=$(sha512_of "$TARGET") || die "could not read $TARGET"
    if [[ $actual == "$SHA512_HEX" ]]; then
      chmod +x -- "$TARGET" || die "could not make $TARGET executable"
      ok "already up to date: $TARGET"
      return
    fi
    if app_is_running "$TARGET"; then
      die "DSH Desktop is running from $TARGET - quit it completely (Ctrl+Q) and run this script again"
    fi
    note "$TARGET holds a different build; replacing it with version $VERSION"
  fi

  TMP_FILE=$(mktemp -- "$dir/.dsh-desktop.part.XXXXXXXX") || die "could not create a file in $dir"
  note 'downloading ...'
  curl -fL --proto '=https' --retry 3 -o "$TMP_FILE" "$URL" || die 'the download failed - run this script again'

  actual=$(sha512_of "$TMP_FILE") || die 'could not read the downloaded file'
  [[ $actual == "$SHA512_HEX" ]] || die 'the downloaded file does not match the checksum in the update feed - nothing was installed'
  ok 'SHA-512 checksum matches the update feed'

  chmod 755 -- "$TMP_FILE" || die 'could not make the downloaded file executable'
  mv -fT -- "$TMP_FILE" "$TARGET" || die "could not move the downloaded file to $TARGET"
  TMP_FILE=''
  ok "installed: $TARGET"
}

check_sandbox() {
  step 'Sandbox'
  local err
  if err=$(bwrap --ro-bind / / /usr/bin/true 2>&1); then
    ok 'bubblewrap can create a sandbox on this kernel'
  else
    warn 'bubblewrap cannot create a sandbox here:'
    note "${err:-(no error message)}"
    note 'unprivileged user namespaces are probably disabled (the default on linux-hardened);'
    note 'the app then also starts without its own Chromium sandbox'
    note 'check with: sysctl kernel.unprivileged_userns_clone user.max_user_namespaces'
  fi
}

print_next_steps() {
  step 'Done'
  cat <<EOF

  Start the app:     $TARGET
                     (after the first start it is also in your application menu)
  First start:       enter your DeepSeek API key, then "Choose workspace"
  Quit completely:   Ctrl+Q - the X button only hides the window
  Update later:      Application menu > Check for Updates..., or run this script again
  Terminal command:  Application menu > Manage dsh Command... > Install (optional)

  DSH Desktop is a developer preview and runs model-written commands on this
  machine. Read the project's SAFETY.md before real use.
EOF
  if [[ $CHANNEL != stable ]]; then
    printf '\n'
    note "the app's own updater follows the stable channel unless you also set"
    note "\"channel\": \"$CHANNEL\" under \"updates\" in this file (it appears after the first start):"
    note "${XDG_CONFIG_HOME:-$HOME/.config}/@deepseek-ai/dsh-desktop/desktop/settings.json"
  fi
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
  [[ $(uname -m) == x86_64 ]] || die 'DSH Desktop for Linux is published for x86-64 only'
  case $CHANNEL in
    stable | develop) ;;
    *) die "unknown DSH_CHANNEL '$CHANNEL' (use stable or develop)" ;;
  esac

  trap cleanup EXIT
  install_system_packages
  read_feed
  install_appimage
  check_sandbox
  print_next_steps
}

main "$@"
