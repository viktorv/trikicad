# PALM for macOS

PALM 0.2 is a native Swift prototype for using a HOPX Triki as a motion controller. It runs in the menu bar and offers configurable profiles for CAD, sculpting, editing and chat workflows.

## Requirements

Apple Silicon Mac, macOS 14 or newer, and Apple command line developer tools to build. Bluetooth is required for Triki. System-wide input requires Accessibility permission.

## Build and test

From this directory run:

```sh
bash tests/run.sh
bash build.sh
open PALM.app
```

Connect Triki from the Sensor menu and calibrate at rest, right tilt, forward tilt and clockwise twist. SolidCraft requires its navigation bridge on port 8765. Other system input modes require Accessibility permission. The app is locally ad-hoc signed.

The haptic test uses macOS feedback on compatible hardware. Triki itself has no haptic actuator. The proposed external haptic board is not implemented in this version.

A downloadable macOS archive is available in the PALM v0.2.0 release. The existing Python TrikiCAD launcher remains available at the repository root.
