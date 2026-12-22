# TrikiCAD

TrikiCAD turns the HOPX Triki into a left-hand 3D mouse for SolidCraft and SculptForge on macOS. Tilt to orbit and twist to zoom while your right hand models or sculpts with a trackpad. The optional 3D-printed enclosure fits the original Ø30 × 7 mm controller and holds it with a threaded ring.

## What is Triki?

HOPX developed Triki, a Bluetooth motion controller the size of a bottle cap. Żabka sells it in Poland for games in its Żappka mobile app. TrikiCAD reads the controller’s gyroscope and accelerometer directly over Bluetooth Low Energy and uses those movements to navigate a 3D viewport. [Meet the HOPX team](https://hopx.co/) · [Żabka’s Triki hardware guide](https://triki.zabka.pl/)

![Two views of the left-hand enclosure](hardware/Triki-Desk.png)

## Native PALM prototype

[PALM 0.2 for macOS](palm-macos/README.md) provides a native Swift menu bar application. Download the app from [PALM v0.2.0](https://github.com/viktorv/trikicad/releases/tag/palm-v0.2.0). The Python TrikiCAD driver remains available below.

## Run on macOS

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

## Calibrate for your grip

In tabletop mode, type `c` and press Enter in the driver terminal. Follow the prompts for rest, right tilt, forward tilt and clockwise twist. Apply the profile. After tightening the ring, hold the enclosure at your preferred angle, type `r` and press Enter, then tilt toward the screen for a second. This aligns both tilt directions to the grip. A normal 45° twist gives roughly 12 zoom steps at medium sensitivity.

```sh
./Start-TrikiCAD.command solidcraft --zoom-control twist --zoom-steps-45 18
```

The [user guide](docs/guide.md) covers the alternative wrist gesture, recovery, calibration and diagnostics.

## Print and assemble

Open [the Bambu Studio project](hardware/Triki-Desk-A1.3mf) for a Bambu Lab A1 with a 0.4 mm nozzle and textured PEI plate. Map the two PLA slots to your spools and slice. Both parts share one plate and print by object at 0.16 mm, with normal supports from the build plate. For other slicers use the [body](hardware/Body.stl) and [ring](hardware/Ring.stl) in millimetres. The [editable SolidCraft assembly](hardware/Triki-Desk.sc) contains both parts.

Remove supports. Seat Triki silver side down with the button accessible through the ring. Hold the tracker through the bottom opening as you tighten the ring by hand, then align it with the terminal command above. The three dimples help you pick up the enclosure in a consistent orientation.

## SpaceMouse compatibility experiment

The [macOS HID probe](experiments/hid/README.md) tests whether the OS can expose a virtual six-axis controller with SpaceMouse Compact identifiers. The two application modes above work independently of 3DxWare. Native 3DxWare recognition remains unverified.

## References

[Triki IMU protocol](https://flopsstuff.github.io/triki/guide/imu-streaming) · [SolidCraft Navigation Bridge](https://github.com/tangency-labs/solidcraft/blob/main/docs/3d-mouse.md#device-apps-the-navigation-bridge) · [CAD Mouse MK2, inspiration for the HID experiment](https://github.com/sb-ocr/cad-mouse-mk2)

TrikiCAD is an independent community project. SpaceMouse and 3DxWare are names of 3Dconnexion products.

## Contributing and license

See [CONTRIBUTING.md](CONTRIBUTING.md) to report motion or print issues and run the tests. The TrikiCAD source code, documentation and enclosure designs are available under the [MIT License](LICENSE).
