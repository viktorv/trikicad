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

## Menu at the cursor

Where the profile says to switch tools, a ring of them opens around the cursor. Tilt toward one to pick it and click to take it. Hold again to close, or leave it for 8 s. On a PALM D in SolidCraft and SculptForge a hold always opens it, and it also has the profile's action.

The cursor, scrolling and clicks need «Универсальный доступ». With an ad-hoc signature, a rebuild loses it: remove PALM from that list and add it again. To keep it, create a self-signed code-signing certificate named «PALM Local» (Keychain Access, Certificate Assistant); `build.sh` then signs with it. Outside SolidCraft, SculptForge, video editors and chats, control is off until you turn it on under «Профили», «Рабочий стол».

Triki's green light is switched on by the app while the button is down.

Turning zooms while orbiting and while panning. After a click, control resumes as soon as the stone is level, without a message about it.

## PALM D pebble

Choose **PALM D** as the enclosure («Корпус») and calibrate with the nose of the stone toward the screen. Calibration has five steps: rest, lean right, lean away, turn clockwise and rest your palm on the stone. One calibration serves both hands.

- Directions stay fixed to the screen while you turn the stone. The turn is added up from the gyroscope and can drift. Point the nose at the screen and press «Задать ноль» to reset it.
- Hold the button and turn the stone to set it straight without zooming. The release then does nothing.
- Everything between flat and the lean of your resting palm (up to 14°), and a fifth beyond it, is neutral, so neither resting nor lifting the hand steers. A push away from you therefore starts once the stone has passed flat.
- A zero taken with your hand on the stone keeps the calibrated flat. So does any zero within 9° of it, or within 5° more than your palm's lean if that is larger.
- Calibrate by leaning the stone as you will while working, about 7° on the first printed shape and 10° on the more rounded one. 3° is the least accepted.

### In the hand

In SolidCraft and SculptForge a click lifts the stone into the hand: pick it up and the model turns with it, one to one.

- Turning the stone about the vertical turns the model, and tipping its top toward or away from you tilts the model. Rolling it sideways does nothing, because neither app can roll a view. How it sits in your fingers does not matter.
- Hold the button and turn to take a new grip: the model stays still.
- A still hold carries out the profile's action, such as fitting the model.
- Click again and put the stone down. Desk control returns once it has rested there.
- Pausing or leaving the app also ends it.

«Скорость» in the profile sets how far the model turns. One to one in SolidCraft rests on about 0.46° for each point of motion, which has not been measured in the app.

This has been tested with simulated sensor data only, not yet with a printed PALM D.

The haptic test uses macOS feedback on compatible hardware. Triki itself has no haptic actuator. The proposed external haptic board is not implemented in this version.

A downloadable macOS archive is available in the PALM v0.2.0 release. The existing Python TrikiCAD launcher remains available at the repository root.
