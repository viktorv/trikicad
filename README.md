# TrikiCAD

**A 3D mouse you print yourself, built around a HOPX Triki.** Tilt it to orbit, turn it to zoom, click the button, while your other hand stays on the trackpad.

![PALM D, a white palm-sized pebble with a green button in the middle](docs/media/hero.png)

This is PALM D, the current design: a palm-sized stone with the bare Triki board inside. Nothing is soldered.

> **An early prototype, built in the open.** The body shown here has been printed and is comfortable to work with. Parts of the newest app have not been tried with real hardware. See [what works today](#what-works-today).

[Build PALM D](hardware/palm-d/README.md) · [Get the app](#software) · [How it got here](#how-it-got-here) · [Help out](#help-wanted)

## Watch it

[![The new PALM D shape, and a lean turning a 3D model](docs/media/palm-d.gif)](docs/media/palm-d.mp4?raw=true)

[Download the full video, with sound](docs/media/palm-d.mp4?raw=true) (MP4, 100 seconds, 8 MB): how the shape came about, how it works and how to build it.

### The app

[![The PALM app: the tool menu at the cursor, and the stone in the hand](docs/media/palm-app.gif)](docs/media/palm-app.mp4?raw=true)

[Download the app video, with sound](docs/media/palm-app.mp4?raw=true) (MP4, 71 seconds, 6 MB): calibration, the menu at the cursor, profiles for each app and voice input. The app's screens are drawn by its own code with demo data. Much of what it shows is experimental, see [what works today](#what-works-today).

## What is Triki?

HOPX developed Triki, a Bluetooth motion controller the size of a bottle cap. Żabka sells it in Poland for games in its Żappka mobile app. This project reads the controller's gyroscope, accelerometer and button directly over Bluetooth Low Energy and uses them to navigate a 3D viewport. [Meet the HOPX team](https://hopx.co/) · [Żabka's Triki hardware guide](https://triki.zabka.pl/)

## The stone

![PALM D from the side, from above, from the palm side and from underneath, about 108 by 102 by 58 millimetres](docs/media/views.png)

- One symmetric shape, for the left or the right hand.
- The whole stone turns and rocks on a small foot, so there is no separate base to hold it.
- A groove in front of the button for the first joint of a finger, and a high back for the palm.
- The board's green LED shines through a dot that marks the front.

## How it goes together

Six printed parts and the Triki board. Threads hold it, without glue.

![Six assembly steps: stud into the foot, foot into the body, board, button, face plate, clamping ring](docs/media/assembly-steps.png)

The [build guide](hardware/palm-d/README.md) has the STL files, print settings and each step in words.

## Pick your way in

| You have | Try | Start here |
| --- | --- | --- |
| A Triki and a Mac | The PALM app, or the Python driver for SolidCraft and SculptForge | [Software](#software) |
| Also a 3D printer | Triki-Desk, a simple holder for the Triki in its own casing | [Print Triki-Desk](#print-triki-desk) |
| Also the will to open your Triki | PALM D, the stone | [Build guide](hardware/palm-d/README.md) and the [app for the stone](#the-app-for-palm-d) |

## What works today

| | Works | Not done yet |
| --- | --- | --- |
| PALM D shell | The newest body is printed and comfortable to work with. On the first print the click was good and the LED showed through the white plastic | More hands than ours to try it |
| [PALM app](palm-macos/README.md), built from source | PALM D support and a menu at the cursor. Tried with a real Triki: calibration, the stone on the Device tab, the menu and starting voice input with Handy | The stone in the hand, the Blender add-on, turning 3D Builds models and most voice input choices are [experimental](palm-macos/README.md#what-has-been-tried) |
| [PALM 0.2.0 download](https://github.com/viktorv/trikicad/releases/tag/palm-v0.2.0) | Menu bar app for the Triki as it comes | Older than the source, with no PALM D support |
| TrikiCAD Python driver | SolidCraft and SculptForge, run from Terminal | Made for the Triki in a holder, not for the stone |

## Software

### PALM for macOS

[PALM](palm-macos/README.md) is a native Swift menu bar application with motion profiles and calibration. It needs an Apple Silicon Mac with macOS 14 or newer. Build it from source for the current features. The [0.2.0 download](https://github.com/viktorv/trikicad/releases/tag/palm-v0.2.0) is older and has no PALM D support.

### The app for PALM D

Build the app from source. You need Apple's command line developer tools.

```sh
git clone https://github.com/viktorv/trikicad.git
cd trikicad/palm-macos
bash build.sh
open PALM.app
```

Choose **PALM D** as the enclosure, point the dot on the stone toward the screen and calibrate. Cursor, scroll and click control need the Accessibility permission.

### TrikiCAD Python driver

Install Python 3.11 or newer with Tk support for the calibration window. Enable Bluetooth, turn on Triki and close any other controller connected to it. Run the launcher from Terminal in the project directory. It creates a local virtual environment and installs the dependencies for the selected mode.

```sh
git clone https://github.com/viktorv/trikicad.git
cd trikicad
./Start-TrikiCAD.command
```

Choose **1** to monitor the sensor, **2** for SolidCraft or **3** for SculptForge. Select gesture **1** for tabletop twist. Let the tracker rest flat for about a second while the driver finds neutral.

| Application | Connection | Controls |
| --- | --- | --- |
| [SolidCraft](https://github.com/tangency-labs/solidcraft/blob/main/docs/3d-mouse.md#device-apps-the-navigation-bridge) | Enable *Navigate with a device app on this computer* in 3D mouse preferences, port 8765 | Orbit and zoom together. Click to switch tilt between orbit and pan. Hold the button about one second and release to fit the model. |
| [SculptForge](https://sculptforge.app/guide/shortcuts.html) | Allow Terminal under *Privacy & Security → Accessibility* and place the pointer over the viewport | Tilt sends right-drag and twist sends scroll while the application is in front. |

**Calibrate for your grip.** In tabletop mode, type `c` and press Enter in the driver terminal. Follow the prompts for rest, right tilt, forward tilt and clockwise twist. Apply the profile. After tightening the ring, hold the enclosure at your preferred angle, type `r` and press Enter, then tilt toward the screen for a second. This aligns both tilt directions to the grip. A normal 45° twist gives roughly 12 zoom steps at medium sensitivity.

```sh
./Start-TrikiCAD.command solidcraft --zoom-control twist --zoom-steps-45 18
```

The [user guide](docs/guide.md) covers the alternative wrist gesture, recovery, calibration and diagnostics.

## How it got here

![Four stages: the Triki-Desk holder, a turning dome study, the first PALM D print, and PALM D today](docs/media/journey.png)

1. **Triki-Desk and the Python driver.** The first release: the Triki in its own casing, held by a threaded ring.
2. **PALM, a native app.** Motion profiles and calibration in the menu bar.
3. **Design studies.** A turning dome on a base with a palm rest, among other shapes. They stayed on screen.
4. **First PALM D print.** One pebble that turns and rocks as a whole. It was good to hold, but heavy to tilt and the button was a reach.
5. **Small foot, new button.** The wide base became a small foot, and the button a dome with thin ribs against rattle.
6. **Trial pads.** Stick-on shapes were tried for the finger and the palm. A groove in front and a high back felt best.
7. **Today.** Those two shapes are part of the body. It is printed and comfortable to work with.

The first version also has an [engineering drawing](docs/media/first-drawing-A3.pdf), made before it was printed. Some parts have changed since.

## Help wanted

This is a good moment to join: the shape is still changing.

- Print PALM D and [tell us](https://github.com/viktorv/trikicad/issues) how it feels in your hand. Photos are welcome.
- Try the [experimental parts of the app](palm-macos/README.md#what-has-been-tried) with a real Triki, especially the stone in the hand, Blender and voice input.
- Make it easier to tilt away from you without lifting your palm.
- Design swappable finger and palm pads. A first snap-in version had play and crunched when pressed hard.
- Draw a parametric source for the newest body.
- Bring it to systems other than macOS.

## Print Triki-Desk

![Two views of the Triki-Desk enclosure](hardware/Triki-Desk.png)

Triki-Desk is the first enclosure. It fits the original Ø30 × 7 mm controller and holds it with a threaded ring, so you don't open the Triki.

Open [the Bambu Studio project](hardware/Triki-Desk-A1.3mf) for a Bambu Lab A1 with a 0.4 mm nozzle and textured PEI plate. Map the two PLA slots to your spools and slice. Both parts share one plate and print by object at 0.16 mm, with normal supports from the build plate. For other slicers use the [body](hardware/Body.stl) and [ring](hardware/Ring.stl) in millimetres. The [editable SolidCraft assembly](hardware/Triki-Desk.sc) contains both parts.

Remove supports. Seat Triki silver side down with the button accessible through the ring. Hold the tracker through the bottom opening as you tighten the ring by hand, then align it with the terminal command above. The three dimples help you pick up the enclosure in a consistent orientation.

## SpaceMouse compatibility experiment

The [macOS HID probe](experiments/hid/README.md) tests whether the OS can expose a virtual six-axis controller with SpaceMouse Compact identifiers. The application modes above work independently of 3DxWare. Native 3DxWare recognition remains unverified.

## References

[Triki IMU protocol](https://flopsstuff.github.io/triki/guide/imu-streaming) · [SolidCraft Navigation Bridge](https://github.com/tangency-labs/solidcraft/blob/main/docs/3d-mouse.md#device-apps-the-navigation-bridge) · [CAD Mouse MK2, inspiration for the HID experiment](https://github.com/sb-ocr/cad-mouse-mk2)

## Contributing and license

TrikiCAD and PALM are made by Viktor and contributors. It is an independent community project, not affiliated with or endorsed by HOPX or Żabka. SpaceMouse and 3DxWare are names of 3Dconnexion products.

See [CONTRIBUTING.md](CONTRIBUTING.md) to report motion or print issues and run the tests. The TrikiCAD source code, documentation and enclosure designs are available under the [MIT License](LICENSE).
