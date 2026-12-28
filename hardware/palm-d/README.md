# Build PALM D

PALM D is a palm-sized stone that holds the bare board of a HOPX Triki. You print six parts and screw them together. Nothing is soldered or glued.

![Exploded view of the clamping ring, face plate, button, Triki board, body, stud and foot](../../docs/media/exploded.png)

**Status.** The newest body, `body.stl`, has been printed and is comfortable to work with. It has the same sockets and threads as the first one.

## You need

- A Triki taken out of its casing: the round board, about 24 mm across, with its coin cell. Opening the casing is at your own risk.
- An FDM printer with a 0.4 mm nozzle and PLA. We print on a Bambu Lab A1 with a textured PEI plate.
- A coin, to tighten the stud.

The device holds a coin cell that anyone can reach by unscrewing the ring. Keep it away from small children.

## Print

All files are in millimetres and already lie the way they print.

| File | Part | Walls, infill | Supports |
| --- | --- | --- | --- |
| [`body.stl`](body.stl) | Body | 3 walls, 35% | None |
| [`foot.stl`](foot.stl) | Foot with a 20 mm flat spot | 4 walls, 20% | None |
| [`stud.stl`](stud.stl) | Stud that joins foot and body | 4 walls, 40% | None |
| [`button.stl`](button.stl) | Button | 3 walls, 100% | Yes |
| [`face-plate.stl`](face-plate.stl) | Face plate with the front dot | 3 walls, 100% | None |
| [`ring.stl`](ring.stl) | Clamping ring | 4 walls, 60% | From the build plate only |

0.2 mm layers work. Use 0.12 mm or variable layer height for a smoother dome. On an A1 the body takes about three hours and 130 g of PLA.

Choose instead, if you like:

| File | Difference | Printed? |
| --- | --- | --- |
| [`body-first-print.stl`](body-first-print.stl) | The first body, without the finger groove and high back. All other parts fit it | Yes |
| [`foot-small.stl`](foot-small.stl) | 14 mm flat spot: lighter to tilt, easier to tip backwards | Not confirmed |
| [`face-plate-smooth.stl`](face-plate-smooth.stl) | No raised dot | Not confirmed |

## Assemble

![Six assembly steps](../../docs/media/assembly-steps.png)

1. Screw the stud into the foot with a coin, slot facing up.
2. Turn the body upside down and screw the foot with its stud into it until it stops.
3. Lay the board in the top of the body, coin cell down. The two notches on its edge sit on the two pegs, which puts the green LED at the front.
4. Set the button on the board with its notch toward the LED.
5. Add the face plate with its dot right above the LED.
6. Screw in the ring until it is snug. If the button stays pressed, back the ring off a little.

To change the coin cell, unscrew only the ring.

The threads have their own profile, made to fit each other when printed. They are not ISO threads.

## Use it

Build the app as described in [the app for PALM D](../../README.md#the-app-for-palm-d). Choose **PALM D** as the enclosure, point the dot toward the screen and calibrate.

## Known issues

- Tilting the stone away from you lifts the palm behind it. The app reaches full speed at a small angle in that direction to make up for it.
- The ribs that stop the button rattling may need a few strokes of a needle file. The ribbed buttons we printed were slightly tight. The ribs in `button.stl` are lower still, and we have not confirmed them in print.

## Edit the shape

[`source/`](source) has the foot, stud, button, face plate and ring as Partdown text files, the part format of Claude's 3D Builds. The body exists only as a mesh, so a parametric body is a welcome contribution. Please [open an issue or a pull request](../../CONTRIBUTING.md) with what you change and whether you printed it.
