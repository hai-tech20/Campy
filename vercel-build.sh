#!/usr/bin/env bash
# Runs on Vercel. Vercel has no Flutter SDK, so fetch a pinned stable channel
# once, then build the web bundle into build/web.
set -e

if [ ! -x .flutter/bin/flutter ]; then
  git clone -q --depth 1 -b stable https://github.com/flutter/flutter.git .flutter
fi

./.flutter/bin/flutter config --no-analytics
./.flutter/bin/flutter pub get
./.flutter/bin/flutter build web --release \
  --dart-define=SUPABASE_PUBLISHABLE_KEY="${SUPABASE_PUBLISHABLE_KEY:-}"
