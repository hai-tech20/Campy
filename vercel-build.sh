#!/bin/sh
# Vercel has no Flutter SDK, so fetch a pinned stable channel once, then build
# the Flutter web bundle into build/web.
#
# Written for POSIX sh so it runs regardless of which shell Vercel uses.

# Vercel's build shell can drop the standard system directories from PATH,
# which makes even `git`/`curl` unresolvable (exit 127). Restore them first.
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

set -e

echo "=== campy build environment ==="
echo "pwd:  $(pwd)"
echo "HOME: ${HOME:-<unset>}"
echo "PATH: $PATH"
for tool in git curl wget tar xz sh bash; do
  if command -v "$tool" >/dev/null 2>&1; then
    echo "found:   $tool -> $(command -v "$tool")"
  else
    echo "MISSING: $tool"
  fi
done
echo "==============================="

FLUTTER_VERSION="3.38.9"
FLUTTER_HOME="${HOME:-$PWD}/flutter"

download_tarball() {
  echo "Downloading the Flutter $FLUTTER_VERSION SDK tarball"
  curl -fsSL \
    "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    -o /tmp/flutter.tar.xz
  tar -xJf /tmp/flutter.tar.xz -C "$(dirname "$FLUTTER_HOME")"
}

if [ ! -x "$FLUTTER_HOME/bin/flutter" ]; then
  echo "Fetching Flutter $FLUTTER_VERSION into $FLUTTER_HOME"
  if command -v git >/dev/null 2>&1 &&
    git clone -q --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_HOME"; then
    echo "Flutter SDK cloned."
  else
    # A shallow clone can fail on a flaky network (or when git is missing), so
    # always fall back to the release tarball instead of aborting the deploy.
    echo "git clone failed or git is unavailable; using the SDK tarball instead"
    rm -rf "$FLUTTER_HOME"
    download_tarball
  fi
fi

export PATH="$FLUTTER_HOME/bin:$PATH"

# Non-fatal: analytics opt-out is best-effort and must never fail the deploy
# (some Flutter versions rename/remove this flag, which used to abort on `set -e`).
flutter config --no-analytics || true

# `flutter pub get` can hit a transient registry/network hiccup on CI; retry
# once before giving up so a single blip does not fail the whole build.
flutter pub get ||
  { echo "flutter pub get failed; retrying in 5s..."; sleep 5; flutter pub get; }

if [ -z "${SUPABASE_PUBLISHABLE_KEY:-}" ]; then
  echo "WARNING: SUPABASE_PUBLISHABLE_KEY is empty; the web build will use the"
  echo "         in-app default key. Set it in the Vercel project to override."
fi

# Only forward a value when it is actually set, so the in-app defaults in
# `app_install_prompt.dart` survive on deploys that do not define every URL.
DEFINES="--dart-define=SUPABASE_PUBLISHABLE_KEY=${SUPABASE_PUBLISHABLE_KEY:-}"
if [ -n "${APP_APK_URL:-}" ]; then
  DEFINES="$DEFINES --dart-define=APP_APK_URL=$APP_APK_URL"
fi
if [ -n "${APP_IOS_URL:-}" ]; then
  DEFINES="$DEFINES --dart-define=APP_IOS_URL=$APP_IOS_URL"
fi
if [ -n "${APP_WINDOWS_URL:-}" ]; then
  DEFINES="$DEFINES --dart-define=APP_WINDOWS_URL=$APP_WINDOWS_URL"
fi
if [ -n "${APP_MACOS_URL:-}" ]; then
  DEFINES="$DEFINES --dart-define=APP_MACOS_URL=$APP_MACOS_URL"
fi

# shellcheck disable=SC2086
flutter build web --release $DEFINES
