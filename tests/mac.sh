#!/bin/sh
# Everything that needs a Mac: the app and the tests. Needs ffmpeg.
set -e
cd "$(dirname "$0")/.."
make app
make test
