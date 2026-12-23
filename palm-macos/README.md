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

## PALM D pebble

Choose **PALM D** as the enclosure («Корпус») and calibrate with the nose of the stone toward the screen. Calibration has five steps: rest, lean right, lean away, turn clockwise and rest your palm on the stone. One calibration serves both hands.

- Directions stay fixed to the screen while you turn the stone. The turn is added up from the gyroscope and can drift. Point the nose at the screen and press «Задать ноль» to reset it.
- Hold the button and turn the stone to set it straight without zooming. The release then does nothing.
- Everything between flat and the lean of your resting palm (up to 14°), and a fifth beyond it, is neutral, so neither resting nor lifting the hand steers. A push away from you therefore starts once the stone has passed flat.
- A zero taken with your hand on the stone keeps the calibrated flat. So does any zero within 9° of it, or within 5° more than your palm's lean if that is larger.
- Calibrate by leaning the stone as you will while working, about 7° on the first printed shape and 10° on the more rounded one. 3° is the least accepted.

This has been tested with simulated sensor data only, not yet with a printed PALM D.

The haptic test uses macOS feedback on compatible hardware. Triki itself has no haptic actuator. The proposed external haptic board is not implemented in this version.

A downloadable macOS archive is available in the PALM v0.2.0 release. The existing Python TrikiCAD launcher remains available at the repository root.
