#!/usr/bin/env bash
# Vercel has no Flutter SDK, so fetch a pinned stable channel once, then
# build the Flutter web bundle into build/web.

# Vercel's build shell can drop the standard system directories from PATH,
# which makes even `bash` and `git` unresolvable (exit 127). Restore them first.
export PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

set -e

FLUTTER_HOME="$HOME/flutter"

if [ ! -x "$FLUTTER_HOME/bin/flutter" ]; then
  echo "Fetching Flutter stable into $FLUTTER_HOME"
  git clone -q --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_HOME"
fi

export PATH="$FLUTTER_HOME/bin:$PATH"

flutter config --no-analytics
flutter pub get
flutter build web --release \
  --dart-define=SUPABASE_PUBLISHABLE_KEY="${SUPABASE_PUBLISHABLE_KEY:-}"
