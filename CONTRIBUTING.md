# Contributing to TrikiCAD

Bug reports, camera profiles and improvements to the printable shapes, [PALM D](hardware/palm-d/README.md) and Triki-Desk, are welcome. Use [GitHub Issues](https://github.com/viktorv/trikicad/issues) to report a problem or discuss a proposed change.

For a motion issue, include the macOS and CAD application versions, the active gesture mode, the movement you made and what the camera did. A few lines of monitor output around the gesture can help reproduce it. Remove device identifiers before posting. For an enclosure issue, include which model file you printed, your slicer settings and where the fit needs adjustment. Photos of your print help.

## Test a change

From the repository root, run the hardware-independent tests with Python 3.11 or newer:

```sh
python3 -m unittest discover -s tests -v
bash -n Start-TrikiCAD.command
```

For Bluetooth changes, try the monitor profile with a tracker and check that motion stops when the tracker returns to neutral. For geometry changes, include the editable design and update the affected print files. In the pull request, describe the behavior you checked and whether you used a physical tracker or printer.
