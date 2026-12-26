import Foundation
import simd

/// A 3D Builds view takes no commands, only what a mouse or a trackpad does. These are the scrolls
/// its model window reads as camera moves: two fingers move the model across the view, with Shift
/// they orbit it, with ⌘ they zoom. They do nothing harmful elsewhere: with the pointer off the
/// model, the page just scrolls.
struct ViewScroll {
    /// One scroll: points right and down, and the keys it says are held.
    struct Event: Equatable { let x: Int32, y: Int32; let flags: UInt64 }
    static let shift: UInt64 = 0x20000
    static let command = KeyStroke.command
    /// The view orbits 0.0055 radians for each dragged point, and counts a scrolled one as 0.9 of that.
    static let radiansPerPoint = 0.9*0.0055
    /// Under 20, two scrolls a browser takes together still do not look like a mouse wheel's notch.
    static let most = 19.0
    /// Zoom is counted as SolidCraft and Blender take it, and this many scrolled points make one.
    static let zoomPoints = 3.0
    private var carry = SIMD2<Double>.zero
    private var closer = 0.0

    /// Orbits by drag points of 0.008 radians each, as the stone in the hand and a tilt are counted.
    mutating func orbit(_ points: SIMD2<Double>) -> Event? {
        move(points*(radians/Air.pointsPerDegree/Self.radiansPerPoint),flags:Self.shift)
    }
    /// Moves the model across the view, point for point.
    mutating func pan(_ points: SIMD2<Double>) -> Event? { move(points,flags:0) }
    /// More than nothing comes closer.
    mutating func zoom(_ amount: Double) -> Event? {
        closer = max(-Self.most,min(Self.most,closer+amount*Self.zoomPoints))
        let whole = closer.rounded(.towardZero)
        guard whole != 0 else { return nil }
        closer -= whole
        return Event(x:0,y:Int32(whole),flags:Self.command)
    }
    private mutating func move(_ points: SIMD2<Double>, flags: UInt64) -> Event? {
        let wanted = carry+points
        func held(_ v: Double) -> Double { max(-Self.most,min(Self.most,v)) }
        var send = SIMD2(held(wanted.x.rounded(.towardZero)),held(wanted.y.rounded(.towardZero)))
        guard send != .zero else { carry = wanted; return nil }
        // With nothing sideways the view takes a scroll for a mouse wheel's and zooms instead, so
        // a still direction is given a point, taken back by the next scroll.
        if send.x == 0 { send.x = 1 }
        if send.y == 0 { send.y = 1 }
        // What was cut off a leap is mostly dropped, or the view would turn on after the stone stops.
        carry = SIMD2(held(wanted.x-send.x),held(wanted.y-send.y))
        return Event(x:Int32(send.x),y:Int32(send.y),flags:flags)
    }
}
