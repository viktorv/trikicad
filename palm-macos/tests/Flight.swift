import Foundation
import simd

/// A stone in the hand. It keeps the desk's axes as its sensor sees them and turns freely.
struct Held {
    let bias = V(1,0,-0.5)
    var right = V(-1,0,0), ahead = V(0,-1,0), up = V(0,0,1)
    var time = 0.0, down = false
    var sense = -1.0 // the calibrated sign of a clockwise turn; +1 reads rotation mirrored
    var events = [Air.Event]()

    /// `clockwise` is how far the stone had been turned on the desk when picked up.
    init(clockwise: Double = 0) {
        let turn = simd_quatd(angle:clockwise*radians,axis:up)
        right = turn.act(right); ahead = turn.act(ahead)
    }
    /// Turns the stone about desk axes (x right, y toward the screen, z up), degrees per second.
    mutating func run(_ air: inout Air,_ spin: V = .zero, seconds: Double = 1) {
        for _ in 0..<Int((seconds*104).rounded()) {
            time += 1.0/104
            let rate = right*spin.x+ahead*spin.y+up*spin.z
            if magnitude(rate) > 0 {
                let turn = simd_quatd(angle:-magnitude(rate)/104*radians,axis:simd_normalize(rate))
                right = turn.act(right); ahead = turn.act(ahead); up = turn.act(up)
            }
            events.append(air.update(Sample(gyro:bias+rate * -sense,acceleration:up,held:down),period:1.0/104,at:time))
        }
    }
    /// Everything dragged since the last call.
    mutating func dragged() -> SIMD2<Double> {
        let sum = events.reduce(SIMD2<Double>.zero) { total, event in
            if case .drag(let d) = event { return total+d } else { return total }
        }
        events.removeAll()
        return sum
    }
    var holds: [Double] { events.compactMap { if case .hold(let d) = $0 { return d } else { return nil } } }
    var landed: Bool { events.contains { if case .down = $0 { return true } else { return false } } }
    mutating func press(_ air: inout Air, seconds: Double,_ spin: V = .zero) {
        down = true; run(&air,spin,seconds:seconds); down = false; run(&air,seconds:0.1)
    }
}

func flightTests() throws {
    var profile = Alignment(normal:V(0,0,1),right:V(8,0,0),forward:V(0,8,0),clockwise:-1,noise:2,rest:1)
    profile.lean = V(0,-3,0)
    let k = Air.pointsPerDegree
    func drags(_ v: SIMD2<Double>,_ x: Double,_ y: Double,_ what: String) {
        precondition(abs(v.x-x*k) < 4 && abs(v.y-y*k) < 4, "\(what) dragged \(v), wanted \(SIMD2(x,y)*k)")
    }
    // The view follows the stone about the desk's own axes, one to one.
    for turned in [0.0,90,200] {
        var stone = Held(clockwise:turned)
        var air = Air(profile,heading:Heading(clockwise:turned,sense:-1),bias:stone.bias)
        stone.run(&air,V(0,0,45),seconds:2)
        drags(stone.dragged(),90,0,"counterclockwise turn, \(turned) deg on the desk,")
        stone.run(&air,V(40,0,0))
        drags(stone.dragged(),0,40,"top tipped toward you, \(turned) deg on the desk,")
        stone.run(&air,V(0,0,45))
        drags(stone.dragged(),45,0,"turn about the vertical while tipped")
        stone.run(&air,V(0,30,0))
        drags(stone.dragged(),0,0,"roll, which the views cannot do,")
    }
    var other = profile
    other.clockwise = 1
    var mirrored = Held()
    mirrored.sense = 1
    var reversed = Air(other,heading:Heading(clockwise:0,sense:1),bias:mirrored.bias)
    mirrored.run(&reversed,V(0,0,45),seconds:2)
    drags(mirrored.dragged(),90,0,"turn on a sensor that calibrates the other way")

    // Gravity puts the vertical right again if some rotation was missed.
    var lost = Held()
    var blind = Air(profile,heading:Heading(),bias:lost.bias)
    lost.run(&blind)
    let missed = simd_quatd(angle:-30*radians,axis:lost.right)
    lost.ahead = missed.act(lost.ahead); lost.up = missed.act(lost.up)
    lost.run(&blind,seconds:3)
    lost.events.removeAll()
    lost.run(&blind,V(0,0,45))
    drags(lost.dragged(),45,0,"turn after 30 degrees went unseen")

    var still = Held()
    var drifting = Air(profile,heading:Heading(),bias:still.bias-V(0,0,1.5))
    still.run(&drifting,seconds:10)
    drags(still.dragged(),0,0,"drift under the noise floor")
    precondition(abs(drifting.heading.turned) < 1,"drift turned the desk directions by \(drifting.heading.turned)")

    var stone = Held()
    var air = Air(profile,heading:Heading(),bias:stone.bias)

    // Holding the button freezes the view so the grip can change; a still hold is passed on.
    stone.press(&air,seconds:1,V(0,0,60))
    precondition(stone.holds.isEmpty,"a regrip was taken as a hold")
    drags(stone.dragged(),0,0,"turning with the button held")
    stone.press(&air,seconds:1)
    precondition(stone.holds.count == 1 && abs(stone.holds[0]-1) < 0.05,"still hold reads \(stone.holds)")

    // A click jolts a held stone and still counts as a click; a quick regrip does not.
    var jolted = air, hand = stone
    hand.events.removeAll()
    hand.press(&jolted,seconds:0.15,V(80,0,0))
    precondition(jolted.landing,"a click that jolted the stone 12 degrees was lost")
    jolted = air; hand = stone; hand.events.removeAll()
    hand.press(&jolted,seconds:0.4,V(0,0,90))
    precondition(!jolted.landing && hand.holds.isEmpty,"a quick regrip was taken as a click")

    // A click sends it back: nothing moves, and it is down only once it rests on the desk.
    stone.events.removeAll()
    stone.press(&air,seconds:0.2)
    precondition(air.landing,"a click did not end the flight")
    stone.run(&air,V(0,0,60))
    precondition(!stone.landed,"landed while turning")
    drags(stone.dragged(),0,0,"turning on the way down")
    stone.press(&air,seconds:0.2)
    precondition(!air.landing,"a second click did not pick it up again")
    stone.run(&air,V(30,0,0),seconds:2) // tipped 60 degrees
    stone.press(&air,seconds:0.2)
    stone.events.removeAll()
    stone.run(&air,seconds:2)
    precondition(!stone.landed,"landed while tipped 60 degrees in the hand")
    stone.run(&air,V(-30,0,0),seconds:2)
    stone.run(&air,seconds:1)
    precondition(stone.landed,"never landed")
    // It was turned in the air, and a push to the desk's right must still read as right.
    let level = air.heading.straighten(stone.right * -8,around:V(0,0,1),sense:-1)
    precondition(magnitude(level-V(8,0,0)) < 0.5,"after landing a push right reads \(level)")

    var app = Air(profile,heading:Heading(),bias:stone.bias)
    app.land()
    precondition(app.landing)

    // A stone in a 3D app has two gestures: a click lifts it, a hold opens the menu.
    var cad = Context.cad.defaults
    precondition([0.2,1,2].map { cad.press($0,lifts:false) } == [.menu,.act,.act],"desk gestures")
    precondition([0.2,1,2].map { cad.press($0,lifts:true) } == [.lift,.menu,.menu],"3D gestures")
    cad.tapCycles = false
    precondition([0.2,1,2].map { cad.press($0,lifts:false) } == [.act,.menu,.menu],"desk gestures, swapped profile")
    precondition([0.2,1,2].map { cad.press($0,lifts:true) } == [.lift,.menu,.menu],"3D gestures, swapped profile")
    print("PASS flight: one to one about desk axes, drift, regrip, hold, click out and back, landing heading")
}
