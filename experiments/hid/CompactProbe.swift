import CoreHID
import Foundation

// Generic Desktop / Multi-axis Controller. Report 1 carries six signed
// 16-bit axes, report 3 has two button bits followed by fourteen padding bits.
let descriptor = Data([
    0x05, 0x01, 0x09, 0x08, 0xa1, 0x01,
    0x85, 0x01, 0x19, 0x30, 0x29, 0x35, 0x16, 0xa2, 0xfe, 0x26, 0x5e, 0x01,
    0x75, 0x10, 0x95, 0x06, 0x81, 0x02,
    0x85, 0x03, 0x05, 0x09, 0x19, 0x01, 0x29, 0x02, 0x15, 0x00, 0x25, 0x01,
    0x75, 0x01, 0x95, 0x02, 0x81, 0x02, 0x75, 0x01, 0x95, 0x0e, 0x81, 0x03,
    0xc0
])

@available(macOS 15, *)
struct ProbeDelegate: HIDVirtualDeviceDelegate {
    func hidVirtualDevice(_ device: HIDVirtualDevice, receivedSetReportRequestOfType type: HIDReportType,
                          id: HIDReportID?, data: Data) async throws {
        throw CocoaError(.featureUnsupported)
    }
    func hidVirtualDevice(_ device: HIDVirtualDevice, receivedGetReportRequestOfType type: HIDReportType,
                          id: HIDReportID?, maxSize: Int) async throws -> Data {
        throw CocoaError(.featureUnsupported)
    }
}

if #available(macOS 15, *) {
    let properties = HIDVirtualDevice.Properties(
        descriptor: descriptor, vendorID: 0x256f, productID: 0xc635,
        transport: .virtual, product: "TrikiCAD Compact compatibility probe",
        manufacturer: "TrikiCAD")
    guard let device = HIDVirtualDevice(properties: properties) else {
        print("CoreHID declined device creation. Check signing and the Virtual HID Device entitlement.")
        exit(2)
    }
    await device.activate(delegate: ProbeDelegate())
    print("CoreHID device active. Move focus to the test viewport within five seconds.")
    try await Task.sleep(for: .seconds(5))
    var axes = Data(repeating: 0, count: 13)
    axes[0] = 1
    try await device.dispatchInputReport(data: axes, timestamp: .now)
    axes[7] = 48 // small positive Rx
    for _ in 0..<10 {
        try await device.dispatchInputReport(data: axes, timestamp: .now)
        try await Task.sleep(for: .milliseconds(20))
    }
    axes[7] = 0
    try await device.dispatchInputReport(data: axes, timestamp: .now)
    print("CoreHID accepted motion and neutral. Verify driver and CAD recognition separately.")
    try await Task.sleep(for: .seconds(2))
} else {
    print("Requires macOS 15 or later.")
    exit(2)
}
