#!/usr/bin/env bash
set -Eeuo pipefail

# NeoFreeBird builder with required flags.
# Usage: build.sh [--sideloaded | --rootless | --trollstore | --rootfull]

is_tty=0
if [[ -t 1 ]]; then is_tty=1; fi
bold='' green='' reset=''
if [[ "$is_tty" -eq 1 ]]; then
  if command -v tput >/dev/null 2>&1; then
    bold="$(tput bold || true)"
    green="$(tput setaf 2 || true)"
    reset="$(tput sgr0 || true)"
  else
    bold='\033[1m'; green='\033[32m'; reset='\033[0m'
  fi
fi

strip_plugins() {
    local ipa
    ipa="$(realpath "$1")"

    local tmp
    tmp=$(mktemp -d)

    unzip -q "$ipa" -d "$tmp"
    rm -rf "$tmp/Payload/Twitter.app/PlugIns" "$tmp/Payload/decrypt.day"

    say "Leaving FLEX out of the launch."
    python3 "$SCRIPT_DIR/scripts/unload_flex.py" "$tmp/Payload/Twitter.app"

    say "Adding the Shortcuts actions."
    python3 "$SCRIPT_DIR/scripts/merge_app_intents.py" "$tmp/Payload/Twitter.app"

    # SideStore compares this to the source. Keep it on the tweak version
    # (7.3.2, then 7.3.3, ...) instead of the bundled X version, which is
    # numerically higher and blocks the update. The original strings are kept
    # so the running app can still tell X it is 12.38.1. Announcing 7.3.x
    # makes X Chat refuse the connection.
    local app_plist="$tmp/Payload/Twitter.app/Info.plist"
    local tweak_version
    tweak_version="$(awk '/^Version:/ {print $2; exit}' "$SCRIPT_DIR/control")"
    if [[ -n "$tweak_version" && -f "$app_plist" ]]; then
        if ! /usr/libexec/PlistBuddy -c 'Print :NFBOriginalShortVersion' "$app_plist" >/dev/null 2>&1; then
            local orig_short orig_build
            orig_short="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_plist")"
            orig_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_plist")"
            /usr/libexec/PlistBuddy -c "Add :NFBOriginalShortVersion string ${orig_short}" "$app_plist"
            /usr/libexec/PlistBuddy -c "Add :NFBOriginalBundleVersion string ${orig_build}" "$app_plist"
        fi
        /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $tweak_version" "$app_plist"
        /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${tweak_version##*.}" "$app_plist"
    fi

    rm -f "$ipa"

    (
        cd "$tmp"
        zip -qry "$ipa" Payload
    )

    rm -rf "$tmp"
}

# The Shortcuts app actions (apps/Shortcuts), built with Xcode for the IPA builds.
SHORTCUTS_FRAMEWORK="apps/Shortcuts/build/Release-iphoneos/NFBShortcuts.framework"
build_shortcuts() {
    require_cmd xcodegen
    say "Building the Shortcuts actions."
    (
        cd "$SCRIPT_DIR/apps/Shortcuts"
        rm -rf build
        xcodegen generate
        xcodebuild -project NFBShortcuts.xcodeproj -target NFBShortcuts -sdk iphoneos \
            -configuration Release SYMROOT="$PWD/build" CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
    )
    [[ -f "$SCRIPT_DIR/$SHORTCUTS_FRAMEWORK/Metadata.appintents/extract.actionsdata" ]] ||
        die "Xcode wrote no App Intents metadata for NFBShortcuts."
}

inject_appex() {
    local ipa
    ipa="$(realpath "$1")"

    local appex="$SCRIPT_DIR/deps/OpenTwitterSafariExtension/OpenTwitterSafariExtension.appex"

    local tmp
    tmp=$(mktemp -d)

    unzip -q "$ipa" -d "$tmp"

    # Temporary until SideStore resigns extensions in this folder
    if [[ "$MODE" == "sideloaded" ]]; then
        local crash_reporter="$tmp/Payload/Twitter.app/Extensions/CrashReporterExtension Production.appex"
        if [[ -d "$crash_reporter" ]]; then
            say "Removing CrashReporterExtension Production.appex for sideloading."
            rm -rf "$crash_reporter"
        fi
    fi

    mkdir -p "$tmp/Payload/Twitter.app/PlugIns"
    cp -R "$appex" "$tmp/Payload/Twitter.app/PlugIns/"

    # iOS refuses the whole install when an embedded extension's version does not
    # match the app. The Safari extension ships as 1.0.
    local app_plist="$tmp/Payload/Twitter.app/Info.plist"
    local appex_plist="$tmp/Payload/Twitter.app/PlugIns/OpenTwitterSafariExtension.appex/Info.plist"
    if [[ -f "$app_plist" && -f "$appex_plist" ]]; then
        local short build
        short="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_plist")"
        build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_plist")"
        /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $short" "$appex_plist"
        /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" "$appex_plist"
    fi
    # Leftover marker from some decrypted IPAs. It is not part of the app.
    rm -rf "$tmp/Payload/decrypt.day"

    rm -f "$ipa"

    (
        cd "$tmp"
        zip -qry "$ipa" Payload
    )

    rm -rf "$tmp"
}

say() { if [[ -n "${bold}${green}${reset}" ]]; then printf "%b%s%b\n" "${bold}${green}" "$1" "${reset}"; else printf "%s\n" "$1"; fi; }
err() { printf "Error: %s\n" "$1" >&2; }
die() { err "$1"; exit 1; }

usage() {
  cat <<EOF
Usage: $(basename "$0") [--sideloaded | --adhoc | --rootless | --trollstore | --rootfull]
TL;DR: You need to select one flag to build NeoFreeBird.

Flags (required):
  --sideloaded   Compile NeoFreeBird as a .ipa so you can sideload it with AltStore, Sideloadly or similar.
  --adhoc        Like --sideloaded, plus the Safari extension that opens x.com links in the app,
                 for signing yourself (Feather, ad-hoc or development certificate).
  --rootless     Compile NeoFreeBird as a .deb file that does not require a jailbreak.
  --trollstore   Compile NeoFreeBird as a .tipa so you can install it using TrollStore.
  --rootfull     Compile NeoFreeBird as a .deb file that requires a jailbreak.

Options:
  -h, --help     Show this help

Branding (name/icons) is applied separately with rebrand.sh on a built IPA.
EOF
}

require_cmd() { command -v "$1" >/dev/null 2>&1 || die "'$1' is required but not found in PATH"; }

require_cmd bash
require_cmd make

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MODE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sideloaded|--sideloaded=*)
      [[ -n "$MODE" ]] && die "Multiple flags provided. Choose one."
      MODE="sideloaded"; shift
      ;;
    --adhoc)
      [[ -n "$MODE" ]] && die "Multiple flags provided. Choose one."
      MODE="adhoc"; shift
      ;;
    --rootless|--rootless=*)
      [[ -n "$MODE" ]] && die "Multiple flags provided. Choose one."
      MODE="rootless"; shift
      ;;
    --trollstore)
      [[ -n "$MODE" ]] && die "Multiple flags provided. Choose one."
      MODE="trollstore"; shift
      ;;
    --rootfull)
      [[ -n "$MODE" ]] && die "Multiple flags provided. Choose one."
      MODE="rootfull"; shift
      ;;
    -h|--help)
      usage; exit 0
      ;;
    --)
      shift; break
      ;;
    -*)
      die "Unknown option: $1"
      ;;
    *)
      # no positional args expected
      die "Unexpected argument: $1"
      ;;
  esac
done

if [[ -z "$MODE" ]]; then
  usage
  exit 2
fi

clean_tree() {
  if [[ -d .theos ]]; then rm -rf .theos; fi
  if [[ -f Makefile ]]; then make clean || true; fi
}

# The ffmpeg stack is built from source, not tracked.
if [[ ! -f "$SCRIPT_DIR/deps/ffmpeg-kit-next/build/lib/libffmpegkit.a" ]]; then
  say "ffmpeg libraries not found; building them from source (this takes a while)."
  git -C "$SCRIPT_DIR" submodule update --init deps/ffmpeg-kit-next/upstream
  "$SCRIPT_DIR/deps/ffmpeg-kit-next/build-ffmpeg.sh"
fi

case "$MODE" in
  adhoc)
    # The sideloaded IPA plus the Safari extension. SideStore cannot install an IPA with
    # extensions in it, so this one is for signing yourself (Feather and the like): the
    # extension needs a profile of its own that covers its bundle ID.
    say "Preparing to compile NeoFreeBird. Argument added: --adhoc."
    clean_tree
    make SIDELOADED=1
    if [[ $? -ne 0 ]]; then
      die "An error occurred when building."
    fi
    if [[ -e ./packages/com.atebits.Tweetie2.ipa ]]; then
      say "Building the IPA."
      if command -v cyan >/dev/null 2>&1; then
        build_shortcuts
        cyan -i packages/com.atebits.Tweetie2.ipa -o packages/NeoFreeBird-adhoc --ignore-encrypted \
          -uwf .theos/obj/debug/zxPluginsInject.dylib .theos/obj/debug/libbhFLEX.dylib \
          .theos/obj/debug/BHTwitter.dylib layout/Library/Application\ Support/BHT/BHTwitter.bundle \
          .theos/obj/debug/CallessKit.dylib "$SHORTCUTS_FRAMEWORK"
        # X's own extensions go (widgets, notifications...), only the Safari one is added.
        strip_plugins packages/NeoFreeBird-adhoc.ipa
        say "Injecting OpenTwitterSafariExtension.appex into the IPA."
        inject_appex packages/NeoFreeBird-adhoc.ipa
      else
        say "Skipping cyan step because it is not installed."
      fi
      say "NeoFreeBird has been successfully built. Enjoy!"
    else
      err "packages/com.atebits.Tweetie2.ipa not found."
    fi
    ;;
  sideloaded)
    say "Preparing to compile NeoFreeBird. Argument added: --sideloaded."
    clean_tree
    make SIDELOADED=1
    if [[ $? -ne 0 ]]; then
      die "An error occurred when building."
    fi
    if [[ -e ./packages/com.atebits.Tweetie2.ipa ]]; then
      say "Building the IPA."
      if command -v cyan >/dev/null 2>&1; then
        build_shortcuts
        cyan -i packages/com.atebits.Tweetie2.ipa -o packages/NeoFreeBird-sideloaded --ignore-encrypted \
          -uwf .theos/obj/debug/zxPluginsInject.dylib .theos/obj/debug/libbhFLEX.dylib \
          .theos/obj/debug/BHTwitter.dylib layout/Library/Application\ Support/BHT/BHTwitter.bundle \
          .theos/obj/debug/CallessKit.dylib "$SHORTCUTS_FRAMEWORK"
        # SideStore rejects this IPA when PlugIns are present: the widget path
        # contains a space, and extension bundle IDs no longer match after
        # SideStore appends the team id. The app itself does not need them.
        strip_plugins packages/NeoFreeBird-sideloaded.ipa
      else
        say "Skipping cyan step because it is not installed."
      fi
      say "NeoFreeBird has been successfully built. Enjoy!"
    else
      err "packages/com.atebits.Tweetie2.ipa not found."
    fi
    ;;
  rootless)
    say "Preparing to compile NeoFreeBird. Argument added: --rootless."
    clean_tree
    export THEOS_PACKAGE_SCHEME="rootless"
    make package
    say "NeoFreeBird has been successfully built. Enjoy!"
    ;;
  trollstore)
    say "Preparing to compile NeoFreeBird. Argument added: --trollstore."
    clean_tree
    make
    if [[ $? -ne 0 ]]; then
      die "An error occurred when building."
    fi
    if [[ -e ./packages/com.atebits.Tweetie2.ipa ]]; then
      say "Merging NeoFreeBird to provided Twitter IPA."
      if command -v cyan >/dev/null 2>&1; then
        cyan -i packages/com.atebits.Tweetie2.ipa -o packages/NeoFreeBird-trollstore.tipa --ignore-encrypted \
          -uwf .theos/obj/debug/BHTwitter.dylib .theos/obj/debug/libbhFLEX.dylib layout/Library/Application\ Support/BHT/BHTwitter.bundle \
          .theos/obj/debug/CallessKit.dylib
        say "Injecting OpenTwitterSafariExtension.appex into the IPA."  
        inject_appex packages/NeoFreeBird-trollstore.tipa
      else
        say "Skipping cyan step because it is not installed."
      fi
      say "NeoFreeBird has been successfully built. Enjoy!"
    else
      err "packages/com.atebits.Tweetie2.ipa not found."
    fi
    ;;
  rootfull)
    say "Preparing to compile NeoFreeBird. Argument added: --rootfull."
    clean_tree
    unset THEOS_PACKAGE_SCHEME || true
    make package
    say "NeoFreeBird has been successfully built. Enjoy!"
    ;;
  *)
    die "Unknown mode: $MODE"
    ;;
esac
