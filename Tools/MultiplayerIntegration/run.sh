#!/bin/bash
# Runs the multiplayer integration harness. Exit code 0 = every check passed.
cd "$(dirname "$0")" && swift run --scratch-path "${TMPDIR:-/tmp}/jeopardy-mp-harness-build" Harness
