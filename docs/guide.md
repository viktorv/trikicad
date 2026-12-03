# Using TrikiCAD on macOS

## Check the connection

Run `./Start-TrikiCAD.command` in Terminal and choose **1** to monitor the sensor. Choose **1** again for tabletop twist. Turn on the tracker, close any web controller connected to it and allow Terminal to use Bluetooth if prompted. Once the sensor stream starts, rest the puck flat and still for a second. Wait for **Neutral calibrated**.

Tilt the puck 5–15° and hold. The reported angle should stay approximately steady. Set it flat and check for **NEUTRAL**. Twist clockwise about 10–20° and look for **ZOOM IN**, then try counterclockwise. Press Ctrl+C to exit.

## Choose a gesture

- **Tabletop twist** (`--zoom-control twist`). Tilt to orbit. Twist clockwise to zoom in or counterclockwise to zoom out. Zoom stops when rotation stops. Tilt and twist work together. To reposition your grip, turn back slowly below the gyro threshold.
- **On-edge wrist** (`--zoom-control edge`). Start on the desk, then lift the puck and rest your wrist on its side at roughly 90°. Pause for half a second to set the center. Twist clockwise 10–15° on the first attempt to teach the direction. Holding the twist keeps zooming. Return to center to stop. Lower the puck to resume tabletop navigation.
- **Button or Option**. With an application name and no gesture flag, a click switches between orbit and tilt-to-zoom. Return to neutral after switching. Use `--zoom-control option` to hold Option for tilt-to-zoom.

While running either of the first two modes, type **1** or **2** in the terminal and press Enter to switch. Rest the puck flat and still before moving again.

## Calibrate and align the enclosure

In tabletop mode type **C** and press Enter. Record one second each at rest, tilted right, tilted toward the screen and turning clockwise. Start each recording with your free hand. The dot shows tilt and the scale shows accumulated zoom. Stop at the yellow markers to check the response. The horizontal and vertical controls reverse the corresponding directions. Set the response to small tilts and the zoom speed separately. Select **Apply profile** to save to `tabletop-profile.json`. Closing the window without saving restores the previous settings.

After tightening the ring, take your usual grip, type **R** and press Enter. Lift the near edge about 8–20° and hold for a second. Return to neutral when the forward direction is saved. This rotates both tilt axes while preserving the previous sensitivity. In tabletop mode a 45° twist at medium gain produces about 12 zoom steps. Use `--zoom-steps-45 18` for a stronger response.

## Move or recover the camera

**SolidCraft.** Enable *Navigate with a device app on this computer* in 3D mouse preferences. Use port 8765 and select SolidCraft in the launcher. In tabletop twist mode, click the tracker to switch between orbit and pan. Hold the button for about one second and release to fit the model. In either tabletop or on-edge mode, flip the puck, pause for half a second and turn it back to switch between orbit and pan. To recover a model outside the viewport, type **F** and press Enter, then switch to SolidCraft within three seconds. If the opposite face is now resting on the table, leave it still for two seconds to set the new neutral.

**SculptForge.** Allow Terminal under *System Settings → Privacy & Security → Accessibility*. Place the pointer over the viewport and return the tracker to neutral. Tilt sends right-drag and zoom sends scroll. If orbit opens the Quick Menu, select *Right drag* in Navigation preferences and turn off *Right click opens the Quick Menu* in Input preferences. Return to neutral to resume brush work.

## Diagnostics

```sh
./Start-TrikiCAD.command solidcraft --zoom-control twist --demo
./Start-TrikiCAD.command solidcraft --zoom-control twist --calibrate
./Start-TrikiCAD.command monitor --zoom-control twist --log-motion
./Start-TrikiCAD.command sculptforge --zoom-control option
```

- Use `--demo` to check the application connection with simulated movements.
- In monitor mode check the **Twist** and **Button** fields. The default uncalibrated gyro threshold is 8°/s for twist zoom and 2°/s in the other modes. Set it with `--gyro-deadzone`.
- Use `--swap-axes`, `--invert-x` or `--invert-y` to change the raw sensor axes. On restart, hold the puck in its desired neutral orientation while it calibrates.
- If several trackers are nearby, pass part of the desired serial number with `--name`. If no tracker appears, check the Bluetooth permission and disconnect other controllers.
- SolidCraft uses a local bridge on `127.0.0.1`. SculptForge receives macOS mouse events.

[Triki IMU protocol](https://flopsstuff.github.io/triki/guide/imu-streaming) · [SolidCraft Navigation Bridge](https://github.com/tangency-labs/solidcraft/blob/main/docs/3d-mouse.md#device-apps-the-navigation-bridge) · [SculptForge shortcuts](https://sculptforge.app/guide/shortcuts.html)
