#!/bin/sh
# Everything that needs a Mac: the app and the tests. ETA's packaging/mac-updates.sh runs it for each change; needs ffmpeg.
set -e
cd "$(dirname "$0")/.."
make app
make test
