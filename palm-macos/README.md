# PALM for macOS

PALM 0.2 is a native Swift prototype for using a HOPX Triki as a motion controller. It runs in the menu bar and offers configurable profiles for CAD, sculpting, editing and chat workflows.

## What has been tried

PALM is a prototype. Tried with a real Triki: calibration, the stone on the Device tab, the menu at the cursor, starting Handy with a click, hold to talk with Handy, connecting by itself and the battery level. Treat everything else as **experimental**, as it has not been confirmed with a real Triki in its present form. That includes:

- the stone in the hand, in SolidCraft, Blender, SculptForge and 3D Builds
- the Blender add-on
- turning 3D Builds models (an earlier version was tried and has been changed since)
- double and triple taps on the stone (worked out from one recording)
- letting Triki sleep and waking it
- voice input in the Claude app, Codex, Claude Code and a shortcut of your own, and Return after a dictation that was not held
- video editors

## Requirements

Apple Silicon Mac, macOS 14 or newer, and Apple command line developer tools to build. Bluetooth is required for Triki. System-wide input requires Accessibility permission.

## Build and test

From this directory run:

```sh
bash tests/run.sh
bash build.sh
open PALM.app
```

On a PALM D resting on the desk, two taps take the stone into your hand (in the 3D apps) and three start or stop voice input; set the stone down and tap twice to put it back. The Device tab switches taps off and shows how many the stone felt. PALM looks for Triki by itself when it opens and after the link drops (press the button if Triki is asleep); Disconnect stops that until you press Connect. After ten minutes untouched it lets Triki go to sleep to spare the battery; a press of the button wakes it (the Device tab switches this off). Calibrate at rest, right tilt, forward tilt and clockwise twist. SolidCraft requires its navigation bridge on port 8765, and for the exact view of a stone in the hand the setting “Agents through MCP”. Other system input modes require Accessibility permission. The app is locally ad-hoc signed.

## Blender

PALM moves Blender's view through a small add-on; nothing in the scene is changed. Click “Blender add-on” at the bottom of the PALM window, drag `palm_blender.py` onto Blender's window, tick “Enable on Install” and press OK. The status line then says “Blender connected”. In Blender, tilt orbits, pans and zooms the largest 3D view, the menu has “Fit model to window” (Blender's View All), and on a PALM D a click lifts the stone into the hand: the view then lies exactly as the stone does, with Z up. Needs Blender 4.2 or newer; tested against Blender 5.3 run as a Python module (`python tests/blender_test.py` with `pip install bpy`), not yet with its window on screen.

## 3D Builds in Claude

A 3D Builds model can be turned with Triki too, in the Claude app and in web browsers (in a browser, first turn on Apps, Desktop). PALM cannot see whether a model is on the screen, so you go in by hand: hold the button, pick “3D Builds” in the menu, and put the pointer on the model. Tilt orbits, turn zooms, the menu has Pan and Zoom, and on a PALM D a click lifts the stone into the hand. “Leave 3D” in the menu goes back, so a click starts voice input again.

PALM sends what two fingers on a trackpad would in the model's window: a scroll with Shift orbits, a plain scroll pans, with ⌘ it zooms. So keep the view's mouse and trackpad setting on “Default”; with the SolidWorks, Onshape, NX or CATIA setting a scroll zooms. Other 3D windows of the page, without swipe-to-pan, read Shift the other way round.

In the hand the model goes over with the stone, so turning the stone upside down, either way, shows the bottom. The view cannot be set outright and does not lean sideways: it moves as far as the stone does from where it was, and a stone rolled past its side shows as the model gone over. Start from the view's home position, as PALM takes it to be there when it works out which way sideways goes while upside down.

## Voice input

The action “Voice input” starts with one click and stops with the next. Pick what it starts under Apps, in the Chat apps or Desktop profile:

- **Handy** (default): Handy has to be running.
- **Each app’s own key**: Control-Shift-D in Codex and ChatGPT, Right ⌘ in Claude (set up as below), Handy elsewhere.
- **Claude app**: turn on Settings, Desktop app, Quick write, “Dictate anywhere”. PALM holds Right ⌘ from one click to the next.
- **Codex app**: PALM holds Control-Shift-D from one click to the next. Check the key in Codex, Settings, Keyboard Shortcuts.
- **My own shortcut**: press “Record shortcut” and the keys, and say whether they are held while you speak or pressed to start and to stop.
- **Claude Code**: type `/voice tap` once. PALM taps Space to start and to send, and terminals count as chat apps.

**Send when dictation ends** (Apps, Chat apps; on until you untick it): once dictation is stopped with a click, the menu or three taps, PALM waits for the words to arrive and presses Return. It knows they have arrived from Handy’s paste, or from the app’s text field growing longer (it reads only the length, and asks Electron apps to tell it). Where it sees neither, it does not send and says so.

**Hold to talk, let go to send** (Apps, Chat apps; off until you tick it): hold the button while you speak and let go. PALM starts and stops the dictation and presses Return the same way. A click opens the menu. It needs Accessibility permission, and with Handy, pasting through the clipboard (its default) and its Auto Submit off.

Neither sends if you switch apps meanwhile; a dictation cut off by a lost Triki stays in the field. Terminals are not included: Return would run what was said as a command.

A held key is let go when you switch apps, pause or lose the Triki, and after two minutes at the latest. All but Handy need Accessibility permission. The key-based choices have not been tried with the apps yet.

## Menu at the cursor

Where the profile says to switch tools, a ring of them opens around the cursor. Tilt toward one to pick it and click to take it, or point at it with the trackpad or mouse and click there. Hold again to close, or leave it for 8 s. On a PALM D in SolidCraft, Blender and SculptForge a hold always opens it, on the desk and in the hand, and it also has the profile's action. A hold on the desk does not wait for a level stone. Where the menu cannot open, a note says why.

The cursor, scrolling and clicks need Accessibility permission. With an ad-hoc signature, a rebuild loses it: remove PALM from that list and add it again. To keep it, create a self-signed code-signing certificate named “PALM Local” (Keychain Access, Certificate Assistant); `build.sh` then signs with it. Outside SolidCraft, Blender, SculptForge, video editors and chats, control is off until you turn it on under Apps, Desktop.

Triki's green light is switched on by the app while the button is down.

The window and the menu bar menu show Triki's battery level when Triki reports one over Bluetooth. A coin cell holds its voltage for long and drops near the end, so read the figure as rough.

Turning zooms while orbiting and while panning. After a click, control resumes as soon as the stone is level, without a message about it.

## PALM D pebble

Choose **PALM D** as the enclosure (Enclosure) and calibrate with the nose of the stone toward the screen. Calibration has five steps: rest, lean right, lean away, turn clockwise and rest your palm on the stone. One calibration serves both hands.

- Directions stay fixed to the screen while you turn the stone, also after it was lifted or flipped: the app follows the stone all the time and takes the nose direction from that whenever it rests. The turn comes from the gyroscope and can drift. Point the nose at the screen and press Set Zero to reset it.
- Hold the button and turn the stone to set it straight without zooming. The release then does nothing.
- Everything between flat and the lean of your resting palm (up to 14°), and a fifth beyond it, is neutral, so neither resting nor lifting the hand steers. A push away from you therefore starts once the stone has passed flat.
- A zero taken with your hand on the stone keeps the calibrated flat. So does any zero within 9° of it, or within 5° more than your palm's lean if that is larger.
- Calibrate by leaning the stone as you will while working, about 7° on the first printed shape and 10° on the more rounded one. 3° is the least accepted.
- Tipping the stone away lifts the palm behind it, so full speed away comes at 4° by default, whatever the calibrated tilt. “Full speed tilting away” under Apps sets it, up to the calibrated tilt. The neutral zone is the same, so nothing triggers that did not before, but beyond it the speed grows faster.

### In the hand

In SolidCraft, Blender and SculptForge a click lifts the stone into the hand: pick it up and the model turns with it, one to one.

- The view is worked out from how the stone lies, not added up from its movements, so bringing the stone back brings the view back.
- In SolidCraft the view is set outright over its control channel, so the model lies as the stone does at every moment, sideways lean included, however fast you turn it: the stone resting with its nose to the screen is the front view, its sole toward you is the bottom view. Only the view's direction is set; pan and zoom stay as they are.
- The channel is SolidCraft's setting “Agents through MCP” (Preferences, Assistant). Its token, in `~/Library/Application Support/SolidCraft/control/`, gives full access to SolidCraft, not only to the view. PALM reads it at a lift, keeps it in memory, sends it only to 127.0.0.1 and asks only for the view.
- With the channel off the app says so, and the view is dragged on from where it was instead, without sideways lean.
- SculptForge takes no roll either: there the view moves on from where it was too.
- The view holds still while the button is down, so a click does not shake it.
- A still hold opens the menu. Tip the stone toward an item and click. Picking a tool sends the stone back to the desk; “Fit model to window” keeps it in the hand.
- Click again and put the stone down. Desk control returns once it has rested there, with the profile's first tool (orbit in SolidCraft).
- Pausing or leaving the app also ends it.

The Device tab draws the stone as it lies, seen from your seat, and names the side of the model it shows: “front” is the stone resting with its nose to the screen. If the drawing and the stone disagree, point the nose at the screen and press Set Zero.

In SolidCraft and Blender the stone is one to one. Where the view is dragged, in SculptForge and without the channel, “Speed” in the profile sets how far the model turns.

The in-hand view in its present form has been tested with simulated sensor data only.

The haptic test uses macOS feedback on compatible hardware. Triki itself has no haptic actuator. The proposed external haptic board is not implemented in this version.

The macOS archive in the PALM v0.2.0 release is older than this source and has no PALM D support, so build from source for what is described here. The existing Python TrikiCAD launcher remains available at the repository root.
