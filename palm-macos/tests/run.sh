#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$PWD/ModuleCache" src/Profiles.swift src/Motion.swift src/Air.swift src/Stone3D.swift src/SolidControl.swift src/ViewScroll.swift src/Take.swift src/Taps.swift src/Outputs.swift tests/Tests.swift tests/Stone.swift tests/Flight.swift tests/Menu.swift tests/Picture.swift tests/Channel.swift tests/Builds.swift tests/Talk.swift tests/Recording.swift tests/Tapping.swift -o tests/Tests
tests/Tests "$@"
