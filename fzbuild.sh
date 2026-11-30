#!/data/data/com.termux/files/usr/bin/bash
# fzbuild: builds Android apps from their source, in Termux, on the phone.
#
# Put each app's source in Documents/fz/sources (a folder, or the .zip from GitHub's
# "Code → Download ZIP"), or fetch it with `fzbuild get <github link>`. Then run `fzbuild`:
# every app found there is built, and its APK lands in Documents/fz/builds/<app>/.
#
#   fzbuild setup         once: installs Java, aapt2 and the Android SDK
#   fzbuild               builds every app in the sources folder
#   fzbuild <name>        builds only the apps whose folder name contains <name>
#   fzbuild get <url>     downloads a GitHub repository into the sources folder (git clone)
#   fzbuild list          shows the apps found and whether they've been built
#   fzbuild version       shows this script's version
#
# Settings (set before the command, e.g. FZ_SRC=~/my-apps fzbuild):
#   FZ_SRC     where sources are       (default: Documents/fz/sources)
#   FZ_OUT     where APKs go            (default: Documents/fz/builds)
#   FZ_TASK    the Gradle task          (default: assembleDebug)
#   FZ_NATIVE  1 = try apps with C/C++ code too (needs ANDROID_NDK_HOME set to an ARM NDK)
#
# Apps are built from a copy in ~/fzbuild/work, because Android won't run programs
# (like gradlew) from shared storage. Debug builds are signed with a debug key: they install
# fine, but can't update the same app installed from a store (uninstall that first).

set -u
SHARED="$HOME/storage/shared"
FZ_SRC="${FZ_SRC:-$SHARED/Documents/fz/sources}"
FZ_OUT="${FZ_OUT:-$SHARED/Documents/fz/builds}"
FZ_TASK="${FZ_TASK:-assembleDebug}"
FZ_NATIVE="${FZ_NATIVE:-0}"
WORK="$HOME/fzbuild/work"
SDK="${ANDROID_HOME:-$HOME/android-sdk}"
# Google's command-line SDK tools (Java, so they run on the phone). Newer ones work too:
# https://developer.android.com/studio#command-line-tools-only
TOOLS_ZIP_URL="${FZ_TOOLS_URL:-https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip}"
VERSION="1.0.0"

say() { printf '\n== %s\n' "$*"; }
warn() { printf '!! %s\n' "$*" >&2; }

need_storage() {
  if [ ! -d "$SHARED" ]; then
    warn "Termux can't see your phone's storage yet. Run: termux-setup-storage (and tap Allow), then try again."
    exit 1
  fi
}

java_home() { # $1 = 17 or 21
  local d="$PREFIX/lib/jvm/java-$1-openjdk"
  [ -d "$d" ] && echo "$d"
}

setup() {
  need_storage
  say "Installing Java 17 and 21, aapt2, git and unzip"
  pkg update -y && pkg install -y openjdk-17 openjdk-21 aapt2 git unzip wget || { warn "pkg install failed"; exit 1; }

  if [ ! -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ]; then
    say "Downloading the Android SDK command-line tools"
    mkdir -p "$SDK/cmdline-tools" && cd "$SDK/cmdline-tools" || exit 1
    wget -q --show-progress -O tools.zip "$TOOLS_ZIP_URL" || { warn "Download failed: $TOOLS_ZIP_URL"; exit 1; }
    rm -rf latest cmdline-tools && unzip -q tools.zip && mv cmdline-tools latest && rm tools.zip
  fi
  export JAVA_HOME="$(java_home 17)"
  say "Accepting the SDK licences and adding platform-tools and Android 35"
  yes | "$SDK/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$SDK" --licenses >/dev/null
  "$SDK/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$SDK" "platform-tools" "platforms;android-35" "build-tools;35.0.0"

  say "Telling Gradle to use Termux's aapt2 (Google's is made for PCs and won't run on a phone)"
  mkdir -p "$HOME/.gradle"
  local props="$HOME/.gradle/gradle.properties"
  touch "$props"
  sed -i '/^android.aapt2FromMavenOverride=/d;/^org.gradle.jvmargs=/d' "$props"
  {
    echo "android.aapt2FromMavenOverride=$PREFIX/bin/aapt2"
    echo "org.gradle.jvmargs=-Xmx2g -Dfile.encoding=UTF-8"
  } >>"$props"

  if ! grep -q 'ANDROID_HOME' "$HOME/.bashrc" 2>/dev/null; then
    echo "export ANDROID_HOME=\"$SDK\"" >>"$HOME/.bashrc"
  fi
  mkdir -p "$FZ_SRC" "$FZ_OUT" "$WORK"
  say "Ready. Put app sources in ${FZ_SRC#"$SHARED"/} and run: fzbuild"
}

# GitHub ZIPs in the sources folder are unpacked once (into a folder of the same name).
unpack_zips() {
  local z name
  for z in "$FZ_SRC"/*.zip; do
    [ -e "$z" ] || continue
    name="$(basename "$z" .zip)"
    [ -d "$FZ_SRC/$name" ] && continue
    say "Unpacking $name.zip"
    mkdir -p "$FZ_SRC/$name" && unzip -q "$z" -d "$FZ_SRC/$name" || warn "Couldn't unpack $z"
  done
}

# The Gradle project's top folder inside a source folder (GitHub ZIPs add one level), or nothing.
project_root() {
  local d
  for d in "$1" "$1"/*/; do
    d="${d%/}"
    if [ -f "$d/gradlew" ] || [ -f "$d/settings.gradle" ] || [ -f "$d/settings.gradle.kts" ]; then
      echo "$d"
      return
    fi
  done
}

projects() {
  local d
  for d in "$FZ_SRC"/*/; do
    [ -d "$d" ] || continue
    [ -n "$(project_root "${d%/}")" ] && basename "$d"
  done
}

# Java 21 for Gradle 8.5 and newer, else 17.
pick_java() {
  local v major minor
  v="$(grep -o 'gradle-[0-9][0-9.]*' "$1/gradle/wrapper/gradle-wrapper.properties" 2>/dev/null | head -1 | cut -d- -f2)"
  major="${v%%.*}"
  minor="$(echo "$v" | cut -d. -f2)"
  if [ -n "$major" ] && { [ "$major" -gt 8 ] || { [ "$major" -eq 8 ] && [ "${minor:-0}" -ge 5 ]; }; }; then
    java_home 21 || java_home 17
  else
    java_home 17 || java_home 21
  fi
}

# Adds the Android platforms the app compiles against (compileSdk 34 → platforms;android-34).
add_platforms() {
  local n
  for n in $(grep -rhoE 'compileSdk(Version)?[ =(]*[0-9]+' "$1" --include='*.gradle' --include='*.kts' --include='*.toml' 2>/dev/null | grep -oE '[0-9]+$' | sort -u) \
           $(grep -rhoE '^(compileSdk|compile-sdk|compileSdkVersion)[ ]*=[ ]*"?[0-9]+' "$1/gradle" 2>/dev/null | grep -oE '[0-9]+$' | sort -u); do
    [ -d "$SDK/platforms/android-$n" ] && continue
    say "Adding Android platform $n"
    JAVA_HOME="$(java_home 17)" "$SDK/cmdline-tools/latest/bin/sdkmanager" --sdk_root="$SDK" "platforms;android-$n" >/dev/null || warn "Couldn't add platforms;android-$n"
  done
}

has_native() {
  [ -n "$(find "$1" -maxdepth 4 \( -name CMakeLists.txt -o -name Android.mk \) -not -path '*/build/*' -print -quit 2>/dev/null)" ] ||
    grep -rqs 'externalNativeBuild' "$1" --include='*.gradle' --include='*.kts'
}

build_one() {
  local name="$1" src root work out log java apks
  src="$FZ_SRC/$name"
  root="$(project_root "$src")"
  out="$FZ_OUT/$name"
  mkdir -p "$out"
  log="$out/build.log"

  if has_native "$root" && [ "$FZ_NATIVE" != 1 ]; then
    warn "$name has C/C++ code, which needs an Android NDK made for ARM phones. Skipped (see FZ_NATIVE at the top of fzbuild)."
    echo "skipped: native code" >"$log"
    return 2
  fi

  say "Copying $name to Termux's own storage"
  work="$WORK/$name"
  mkdir -p "$work"
  # Only what changed is copied again; build folders stay, so rebuilds are quicker.
  if command -v rsync >/dev/null; then
    rsync -a --delete --exclude build --exclude .gradle "$root/" "$work/"
  else
    cp -r "$root/." "$work/"
  fi
  echo "sdk.dir=$SDK" >"$work/local.properties"
  [ -f "$work/gradlew" ] && chmod +x "$work/gradlew"

  add_platforms "$work"
  java="$(pick_java "$work")"
  [ -z "$java" ] && { warn "No Java found: run fzbuild setup"; return 1; }

  say "Building $name ($FZ_TASK, Java ${java##*java-}); the first build downloads Gradle and can take a while"
  (
    cd "$work" || exit 1
    export JAVA_HOME="$java" ANDROID_HOME="$SDK" ANDROID_SDK_ROOT="$SDK"
    if [ -f gradlew ]; then bash ./gradlew "$FZ_TASK" --no-daemon --console=plain
    else gradle "$FZ_TASK" --no-daemon --console=plain
    fi
  ) >"$log" 2>&1
  local status=$?

  apks="$(find "$work" -path '*/build/outputs/apk/*' -name '*.apk' -newer "$work/local.properties" 2>/dev/null)"
  if [ $status -eq 0 ] && [ -n "$apks" ]; then
    echo "$apks" | while read -r a; do cp "$a" "$out/"; done
    say "$name built: $(echo "$apks" | wc -l) APK(s) in ${out#"$SHARED"/}"
    return 0
  fi
  warn "$name didn't build. The end of the log (all of it is in ${log#"$SHARED"/}):"
  tail -n 25 "$log" >&2
  grep -m1 -i 'aapt2' "$log" >/dev/null && warn "Looks like an aapt2 problem: run fzbuild setup again."
  return 1
}

build_all() {
  need_storage
  [ -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ] || { warn "Run fzbuild setup first."; exit 1; }
  mkdir -p "$FZ_SRC" "$FZ_OUT" "$WORK"
  unpack_zips
  local filter="${1:-}" name ok=() bad=() skipped=()
  for name in $(projects); do
    [ -n "$filter" ] && [[ "$name" != *"$filter"* ]] && continue
    build_one "$name"
    case $? in 0) ok+=("$name") ;; 2) skipped+=("$name") ;; *) bad+=("$name") ;; esac
  done
  if [ ${#ok[@]} -eq 0 ] && [ ${#bad[@]} -eq 0 ] && [ ${#skipped[@]} -eq 0 ]; then
    warn "No apps found in ${FZ_SRC#"$SHARED"/}. Put a source folder or GitHub .zip there, or use: fzbuild get <link>"
    exit 1
  fi
  say "Done. Built: ${ok[*]:-none}. Failed: ${bad[*]:-none}. Skipped: ${skipped[*]:-none}."
  [ ${#ok[@]} -gt 0 ] && echo "Open ${FZ_OUT#"$SHARED"/} in File Zone and tap an APK to install it."
}

case "${1:-}" in
  setup) setup ;;
  get)
    need_storage
    [ -z "${2:-}" ] && { warn "Usage: fzbuild get https://github.com/owner/repo"; exit 1; }
    mkdir -p "$FZ_SRC"
    repo="${2%.git}"
    git clone --depth 1 --recurse-submodules "$repo" "$FZ_SRC/$(basename "$repo")" && say "Got it. Now run: fzbuild $(basename "$repo")"
    ;;
  list)
    need_storage
    unpack_zips
    for name in $(projects); do
      if ls "$FZ_OUT/$name"/*.apk >/dev/null 2>&1; then echo "  $name  (built)"; else echo "  $name"; fi
    done
    ;;
  version | --version) echo "fzbuild $VERSION" ;;
  -h | --help | help) sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) build_all "${1:-}" ;;
esac
