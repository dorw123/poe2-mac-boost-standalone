#!/bin/zsh
# PoE2 Mac Boost for the STANDALONE Path of Exile 2 client (no Steam).
#
#   ./poe2-boost-standalone.sh setup     find the game, build boost from source, (optionally) create a launcher
#   ./poe2-boost-standalone.sh play      start PoE 2 with boost
#   ./poe2-boost-standalone.sh check     show the boost log (did it load, FPS health lines)
#   ./poe2-boost-standalone.sh on|off    enable / disable boost
#   ./poe2-boost-standalone.sh cpu-on|cpu-off   EXPERIMENTAL: keep game threads on the performance cores
#
# Builds github.com/Hoipang/poe2-mac-boost at a pinned, reviewed commit and applies patches/standalone.py.
# The game's files are never modified: the library is only loaded when the game is started through this tool.
set -euo pipefail
SCRIPT=${0:A}
HERE=${SCRIPT:h}

REPO="https://github.com/Hoipang/poe2-mac-boost.git"
COMMIT="4db953895a89c049b4b4216bd8a826ba1bda709e"   # v0.1.1
DEST="$HOME/Library/Application Support/poe2-mac-boost"
SRC="${POE2_BOOST_SRC:-$DEST/src}"
LIB="$DEST/libpoe2boost.dylib"
APP_FILE="$DEST/game-app-path"
LOG="$HOME/Library/Logs/poe2-mac-boost.log"
LAUNCHER_APP="$HOME/Applications/PoE2 Boost Launcher.app"
STEAM_ID="com.GGG.PathOfExile2"

red()   { print -P "%F{red}$*%f"; }
green() { print -P "%F{green}$*%f"; }
info()  { print -P "%F{cyan}▸%f $*"; }

find_patch() {
  local p
  for p in "$HERE/patches/standalone.py" "$HERE/standalone.py"; do
    [[ -f $p ]] && { print -r -- "$p"; return 0; }
  done
  return 1
}

# ---------- locate the game ----------
find_game() {
  local candidates=()
  candidates+=(${(f)"$(mdfind "kMDItemCFBundleIdentifier == 'com.GGG.*'" 2>/dev/null)"})
  candidates+=(/Applications/*Path*Exile*2*.app(N) /Applications/Utilities/*Path*Exile*2*.app(N) "$HOME"/Applications/*Path*Exile*2*.app(N))
  for app in $candidates; do
    [[ -d $app && $app == *.app ]] || continue
    [[ $app == *"Steam"* || $app == *"steamapps"* ]] && continue
    local id; id=$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null || true)
    [[ $id == com.GGG.PathOfExile2* ]] && { print -r -- "$app"; return 0; }
  done
  return 1
}

# ---------- can the library be loaded at all? ----------
check_game() {
  local app=$1 id exe ents flags
  id=$(defaults read "$app/Contents/Info" CFBundleIdentifier)
  exe=$(defaults read "$app/Contents/Info" CFBundleExecutable)
  info "Game: $app"
  info "Bundle ID: $id · executable: $exe · arch: $(lipo -archs "$app/Contents/MacOS/$exe" 2>/dev/null)"

  flags=$(codesign -dv "$app" 2>&1 | grep -o 'flags=[^ ]*' || true)
  ents=$(codesign -d --entitlements - "$app" 2>/dev/null || true)
  info "Signature: ${flags:-unknown}"

  local ok=1
  if [[ $flags == *runtime* ]]; then
    if [[ $ents == *allow-dyld-environment-variables* ]]; then green "  ✓ allows DYLD_INSERT_LIBRARIES"
    else red "  ✗ hardened runtime without allow-dyld-environment-variables: macOS will ignore the boost"; ok=0; fi
    if [[ $ents == *disable-library-validation* ]]; then green "  ✓ accepts locally signed libraries"
    else red "  ✗ library validation is on: an ad-hoc signed library will be rejected"; ok=0; fi
  else
    green "  ✓ no hardened runtime: the library can load"
  fi
  [[ $id != $STEAM_ID ]] && info "Bundle ID differs from the Steam build ($STEAM_ID): building boost for $id"
  return $(( ok ? 0 : 1 ))
}

# ---------- build from source ----------
build_lib() {
  local game_id=$1 patch
  patch=$(find_patch) || { red "patches/standalone.py not found next to this script"; exit 1; }

  if [[ ! -d $SRC/.git ]]; then
    info "Cloning upstream source into $SRC"
    mkdir -p "${SRC:h}"
    git clone --quiet "$REPO" "$SRC"
  fi
  git -C "$SRC" fetch --quiet origin "$COMMIT" 2>/dev/null || git -C "$SRC" fetch --quiet origin
  git -C "$SRC" checkout --quiet --force "$COMMIT"

  # The library only activates in the game it was built for.
  if [[ $game_id != $STEAM_ID ]]; then
    sed -i '' "s/#define GAME_BUNDLE_ID \".*\"/#define GAME_BUNDLE_ID \"$game_id\"/" "$SRC/src/main.m"
  fi
  info "Applying standalone patch"
  /usr/bin/python3 -I "$patch" "$SRC/src/main.m" >/dev/null

  info "Building the library (clang, Command Line Tools)…"
  rm -f "$SRC/build/libpoe2boost.dylib"
  make -C "$SRC" --quiet build/libpoe2boost.dylib
  mkdir -p "$DEST"
  cp "$SRC/build/libpoe2boost.dylib" "$LIB"
  codesign -f -s - "$LIB" >/dev/null 2>&1
  git -C "$SRC" checkout --quiet -- src/main.m
  green "  ✓ $LIB"
}

# ---------- optional double-click launcher ----------
make_launcher_app() {
  mkdir -p "$LAUNCHER_APP/Contents/MacOS"
  cat > "$LAUNCHER_APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>launch</string>
  <key>CFBundleIdentifier</key><string>io.github.poe2-mac-boost-standalone.launcher</string>
  <key>CFBundleName</key><string>PoE2 Boost Launcher</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSUIElement</key><true/>
</dict></plist>
EOF
  cat > "$LAUNCHER_APP/Contents/MacOS/launch" <<EOF
#!/bin/zsh
exec "$SCRIPT" play
EOF
  chmod +x "$LAUNCHER_APP/Contents/MacOS/launch"
  codesign -f -s - "$LAUNCHER_APP" >/dev/null 2>&1 || true
  green "  ✓ Launcher: $LAUNCHER_APP"
}

# ---------- commands ----------
cmd_setup() {
  xcode-select -p >/dev/null 2>&1 || { red "Command Line Tools missing: run xcode-select --install"; exit 1; }
  local app
  if [[ -n ${GAME:-} ]]; then
    app=$GAME
  else
    app=$(find_game) || { red "Path of Exile 2 (standalone) not found. Pass it: GAME=\"/path/Path of Exile 2.app\" $SCRIPT setup"; exit 1; }
  fi
  if ! check_game "$app"; then
    red "This client does not allow loading the library, so boost cannot work without re-signing the game."
    red "That is not done automatically (it breaks game updates). Please open an issue with the output above."
    exit 2
  fi
  local id; id=$(defaults read "$app/Contents/Info" CFBundleIdentifier)
  build_lib "$id"
  print -r -- "$app" > "$APP_FILE"
  [[ -f "$DEST/settings.json" ]] || print '{"enabled": true, "concurrent_compute": true, "notch": false, "small_passes": true, "merge_passes": true}' > "$DEST/settings.json"
  if [[ -n ${POE2_NO_LAUNCHER:-} ]]; then
    green "Done. Boost is built and installed."
  else
    make_launcher_app
    green "Done. Start the game with:  $SCRIPT play   (or \"PoE2 Boost Launcher\" in ~/Applications)"
  fi
}

cmd_play() {
  [[ -f $LIB && -f $APP_FILE ]] || { red "Run first: $SCRIPT setup"; exit 1; }
  local app; app=$(<"$APP_FILE")
  [[ -d $app ]] || { red "Game no longer at $app: run setup again"; exit 1; }
  if [[ -f "$DEST/disabled" ]]; then
    info "Boost disabled: starting the game normally"
    exec /usr/bin/open -a "$app"
  fi
  info "Starting PoE 2 with boost… (use fullscreen, ⌘+Enter, so macOS Game Mode kicks in)"
  exec /usr/bin/open -W -n -a "$app" --env "DYLD_INSERT_LIBRARIES=$LIB"
}

cmd_check() {
  [[ -f $LOG ]] || { red "No log at $LOG: boost has never loaded in the game."; exit 1; }
  info "Last lines of $LOG:"
  tail -25 "$LOG"
  echo
  info "Sessions and FPS (health) lines:"
  grep -E "loaded \\(standalone|cpu qos|health" "$LOG" | tail -12 || true
}

case ${1:-} in
  setup)   cmd_setup ;;
  play)    cmd_play ;;
  check)   cmd_check ;;
  on)      rm -f "$DEST/disabled"; green "Boost enabled." ;;
  off)     mkdir -p "$DEST"; touch "$DEST/disabled"; green "Boost disabled. Enable again with: $SCRIPT on" ;;
  cpu-on)  mkdir -p "$DEST"; touch "$DEST/cpu_qos"; green "CPU experiment on (applies on the next game start)." ;;
  cpu-off) rm -f "$DEST/cpu_qos"; green "CPU experiment off (applies on the next game start)." ;;
  *) print "Usage: $SCRIPT {setup|play|check|on|off|cpu-on|cpu-off}"; exit 1 ;;
esac
