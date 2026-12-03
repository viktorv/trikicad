# Compact compatibility probe for macOS

This standalone Swift experiment presents a virtual multi-axis controller using the Compact vendor and product IDs (256f:c635), six 16-bit axes and a two-button input descriptor. Its product name identifies it as a TrikiCAD probe. It reads no Bluetooth data. After activation it waits five seconds, sends a brief synthetic Rx motion and returns to neutral. It exits after the test.

With a macOS 15+ SDK and Swift toolchain, build and run from the repository root:

```sh
xcrun swiftc experiments/hid/CompactProbe.swift -o /tmp/trikicad-compact-probe
/tmp/trikicad-compact-probe
```

On the development Mac (macOS 27.3, SDK 27.0), compilation succeeded. The plain command-line build returned exit code 2 because the CoreHID device initializer returned nil. The build had no Virtual HID Device entitlement. 3DxWare was not found on that Mac. No input reports reached an application in this test.

For an authorized signing setup, use the Virtual HID Device capability in a macOS target and a matching provisioning profile. Run the probe again, check device visibility during its five-second delay, then check recognition in 3DxWare and camera motion in a supported CAD viewport. Successful report dispatch alone only confirms acceptance by CoreHID. The probe implements basic input reports and does not implement vendor-specific feature exchanges.

[Apple virtual HID device API](https://developer.apple.com/documentation/corehid/hidvirtualdevice) · [Apple entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.hid.virtual.device) · [3Dconnexion supported applications](https://3dconnexion.com/us/software/)
