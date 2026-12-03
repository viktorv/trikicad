#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

if [[ "$(uname -s)" != Darwin ]]; then
  echo 'This launcher requires macOS.'
  exit 1
fi

if [[ $# == 0 ]]; then
  printf '\n1. Monitor Triki gestures\n2. SolidCraft\n3. SculptForge\n\n'
  read -r -p 'Select mode [1]: ' choice
  case "$choice" in
    1|'') set -- monitor ;;
    2) set -- solidcraft ;;
    3) set -- sculptforge ;;
    *) echo 'Choose 1, 2 or 3.'; exit 1 ;;
  esac
  printf '\n1. Tabletop twist zoom\n2. On-edge wrist zoom\n'
  read -r -p 'Select gesture [1]: ' gesture
  case "$gesture" in
    1|'') set -- "$@" --zoom-control twist ;;
    2) set -- "$@" --zoom-control edge ;;
    *) echo 'Choose 1 or 2.'; exit 1 ;;
  esac
fi

if [[ ! -x .venv/bin/python ]]; then
  candidate=python3
  if ! "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null; then
    echo 'Python 3.11 or newer is required: https://www.python.org/downloads/macos/'
    exit 1
  fi
  "$candidate" -m venv .venv
fi

profile="$1"
if [[ "$profile" == sculptforge ]]; then
  if ! .venv/bin/python -c 'import bleak, AppKit, Quartz' 2>/dev/null; then
    .venv/bin/python -m pip install 'bleak>=0.22,<4' pyobjc-framework-Cocoa pyobjc-framework-Quartz
  fi
elif [[ "${*}" != *--demo* ]]; then
  if ! .venv/bin/python -c 'import bleak' 2>/dev/null; then
    .venv/bin/python -m pip install 'bleak>=0.22,<4'
  fi
fi

exec .venv/bin/python -u trikicad.py "$@"
