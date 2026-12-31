import Foundation
import simd

/// Double and triple taps on a stone resting on the desk, told from the raw sensor. A tap jolts it
/// and turns it a little; a knock on the desk jolts it without turning it, the button says when it is
/// a click, and a stone that is being moved was not at rest first.
struct Taps {
    private var last:V?, still:V? // the reading before, and the last one without any shake
    private var calmSince:Double?
    private var t = 0.0 // counted in readings, as Bluetooth delivers them in bursts
    private var pressed = -10.0, loud = -10.0 // the last time the button was down, and the last jolt
    private struct Group { var count:Int, onset:Double, turned:Double; let before:V }
    private var group:Group?
    /// The taps taken so far in the group being heard, for showing; 0 between groups.
    private(set) var felt = 0

    /// One reading as it came from the sensor. Returns 2 or 3 once such a group of taps has ended.
    mutating func add(_ s:Sample,every period:Double = 1.0/104)->Int? {
        t += period
        let previous = last
        let jolt = previous.map { magnitude(s.acceleration-$0) } ?? 0
        let spin = magnitude(s.gyro)
        let rested = calmSince.map { t-$0 >= 0.15 } ?? false
        last = s.acceleration
        let fresh = t-loud >= 0.04 // the last ring has died down
        if jolt > 0.08 { loud = t }
        if s.held { pressed = t }
        if jolt <= 0.08 && spin < 5 { if calmSince == nil { calmSince = t } } else { calmSince = nil }
        if jolt < 0.03 && spin < 5 { still = s.acceleration }

        guard var g = group else {
            felt = 0
            if jolt > 0.08, rested, t-pressed >= 0.3, let still { group = Group(count:1,onset:t,turned:spin,before:still) }
            return nil
        }
        group = nil
        if spin > 60 || t-pressed < 0.3 { felt = 0; return nil }
        // A tap rings for up to a quarter of a second, so another one begins only after a lull.
        if t-g.onset <= 0.15 { g.turned = max(g.turned,spin) }
        else if g.turned < 5 { felt = 0; return nil }
        else { felt = g.count }
        if jolt > 0.08 && fresh && t-g.onset > 0.18 { g.count += 1; g.onset = t; g.turned = spin }
        else if t-g.onset >= 0.5 {
            let same = angle(simd_normalize(s.acceleration),simd_normalize(g.before)) < 5
            return rested && same && (2...3).contains(g.count) ? g.count : nil
        }
        group = g
        return nil
    }
}
