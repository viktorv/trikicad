#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")"

if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Этот запуск предназначен для macOS.'
  exit 1
fi

if [[ $# == 0 ]]; then
  printf '\n1. Проверить жесты Triki\n2. SolidCraft\n3. SculptForge\n\n'
  read -r -p 'Выбери режим [1]: ' choice
  case "$choice" in
    1|'') set -- monitor ;;
    2) set -- solidcraft ;;
    3) set -- sculptforge ;;
    *) echo 'Выбери 1, 2 или 3.'; exit 1 ;;
  esac
  printf '\n1. Зум поворотом плашмя\n2. Зум на ребре\n'
  read -r -p 'Выбери жест [1]: ' gesture
  case "$gesture" in
    1|'') set -- "$@" --zoom-control twist ;;
    2) set -- "$@" --zoom-control edge ;;
    *) echo 'Выбери 1 или 2.'; exit 1 ;;
  esac
fi

if [[ ! -x .venv/bin/python ]]; then
  candidate=python3
  if ! "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null; then
    echo 'Нужен Python версии 3.11 или новее: https://www.python.org/downloads/macos/'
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
