import Foundation
import simd

/// The calibration of a sensor that reports up (+1) or down (-1) at rest, and rotation as it is (+1) or mirrored (-1).
func sensorProfile(up a: Double = 1, turn g: Double = 1) -> Alignment {
    var p = Alignment(normal:V(0,0,a),right:V(8*a,0,0),forward:V(0,8*a,0),clockwise:-g*a,noise:2,rest:1)
    p.lean = V(0,-3*a,0)
    return p
}

/// A stone in the hand. It keeps the desk's axes as its sensor sees them and turns freely.
struct Held {
    let bias = V(1,0,-0.5)
    var right = V(-1,0,0), ahead = V(0,-1,0), up = V(0,0,1)
    var time = 0.0, down = false, speed = 1.0
    var gravitySign = 1.0, turnSign = 1.0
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
            let sample = Sample(gyro:bias+rate*turnSign,acceleration:up*gravitySign,held:down)
            events.append(air.update(sample,period:1.0/104,at:time,speed:speed))
        }
    }
    /// Everything the view was turned since the last call, in degrees: right, then down.
    @discardableResult
    mutating func dragged() -> SIMD2<Double> {
        var sum = SIMD2<Double>.zero
        for case .turn(let d) in events {
            precondition(d.z == 0,"a view without roll was rolled by \(d.z)")
            sum += SIMD2(d.x,d.y)
        }
        events.removeAll()
        return SIMD2(sum.x/Air.pointsPerDegree,sum.y/Air.pointsPerDegree)
    }
    var landed: Bool { events.contains { if case .down = $0 { return true } else { return false } } }
    var holds: Int { events.filter { if case .hold = $0 { return true } else { return false } }.count }
    var clicks: [Double] { events.compactMap { if case .click(let d) = $0 { return d } else { return nil } } }
    mutating func press(_ air: inout Air, seconds: Double,_ spin: V = .zero) {
        down = true; run(&air,spin,seconds:seconds); down = false; run(&air,seconds:0.1)
    }
    /// Turns straight back to where the desk's axes were, by the one rotation that does it.
    mutating func goBack(_ air: inout Air, to start: (V,V,V)) {
        func column(_ v: V) -> V { start.0*simd_dot(v,right)+start.1*simd_dot(v,ahead)+start.2*simd_dot(v,up) }
        let x = column(V(1,0,0)), y = column(V(0,1,0)), z = column(V(0,0,1))
        let angle = acos(max(-1,min(1,(x.x+y.y+z.z-1)/2)))
        guard angle > 0.001 else { return }
        let axis = simd_normalize(V(y.z-z.y,z.x-x.z,x.y-y.x))
        let rate = axis*(-angle/radians/2) // two seconds, in the sensor's frame
        run(&air,V(simd_dot(rate,right),simd_dot(rate,ahead),simd_dot(rate,up)),seconds:2)
    }
}

/// SolidCraft as its bridge takes orbit and roll: points queue per axis, no more than a second's
/// worth, at 250 a second and 0.008 radians each, and the tilt stops at straight up and down.
struct SolidView {
    var angles = V.zero // yaw, pitch, roll, degrees
    private var queued = V.zero
    mutating func take(_ events: inout [Air.Event]) {
        var fresh = V.zero
        for case .turn(let d) in events { fresh += d }
        events.removeAll()
        for i in 0..<3 {
            queued[i] = max(-250,min(250,queued[i]+fresh[i]))
        }
    }
    mutating func frame(_ seconds: Double) {
        for i in 0..<3 {
            let step = max(-250*seconds,min(250*seconds,queued[i]))
            queued[i] -= step
            angles[i] += step*0.008/radians
        }
        angles.y = max(-90,min(90,angles.y))
    }
    /// How far what SolidCraft shows is from how the stone lies, degrees.
    func off(_ pose: Pose) -> Double {
        let yaw = simd_quatd(angle:angles.x*radians,axis:V(0,0,1))
        let pitch = simd_quatd(angle:angles.y*radians,axis:V(1,0,0))
        let roll = simd_quatd(angle:angles.z*radians,axis:V(0,1,0))
        return [V(1,0,0),V(0,1,0),V(0,0,1)].map { angle(roll.act(pitch.act(yaw.act($0))),pose.place($0)) }.max()!
    }
}

/// Moves the stone as `run` does, with SolidCraft taking what it is sent.
func show(_ stone: inout Held,_ air: inout Air,_ solid: inout SolidView,_ spin: V = .zero,seconds: Double = 1) {
    for _ in 0..<Int((seconds*104).rounded()) {
        stone.run(&air,spin,seconds:1.0/104)
        solid.take(&stone.events)
        solid.frame(1.0/104)
    }
}

func near(_ a: V,_ b: V) -> Bool { magnitude(a-b) < 0.05 }

func flightTests() throws {
    let profile = sensorProfile()
    func start(_ stone: Held, heading: Heading = Heading(), _ p: Alignment? = nil) -> Air {
        Air(p ?? profile,pose:Pose(p ?? profile,heading:heading),bias:stone.bias)
    }
    func drags(_ v: SIMD2<Double>,_ x: Double,_ y: Double,_ what: String) {
        let turns = ((v.x-x)/360).rounded()*360 // a whole turn of the view is the same view
        precondition(abs(v.x-x-turns) < 2 && abs(v.y-y) < 2, "\(what) dragged \(v) degrees, wanted (\(x), \(y))")
    }
    // The view follows the stone one to one, however the stone was turned on the desk,
    // and whichever way the sensor counts.
    for turned in [0.0,90,200] {
        var stone = Held(clockwise:turned)
        var air = start(stone,heading:Heading(clockwise:turned,sense:-1))
        stone.run(&air)
        drags(stone.dragged(),0,0,"picking it up, \(turned) deg on the desk,")
        stone.run(&air,V(0,0,45),seconds:2)
        drags(stone.dragged(),90,0,"counterclockwise turn, \(turned) deg on the desk,")
        stone.run(&air,V(0,0,-45),seconds:2)
        stone.run(&air,V(40,0,0))
        drags(stone.dragged(),-90,40,"top tipped toward you, \(turned) deg on the desk,")
    }
    for (a,g) in [(1.0,-1.0),(-1,1),(-1,-1)] {
        var stone = Held()
        stone.gravitySign = a; stone.turnSign = g
        var air = start(stone,sensorProfile(up:a,turn:g))
        stone.run(&air)
        stone.run(&air,V(0,0,45),seconds:2)
        drags(stone.dragged(),90,0,"turn, sensor up \(a) turn \(g),")
        stone.run(&air,V(0,0,-45),seconds:2)
        stone.run(&air,V(40,0,0))
        drags(stone.dragged(),-90,40,"tip, sensor up \(a) turn \(g),")
    }

    // Bottom, back and top are each where the stone shows them.
    var faces = Held()
    var look = start(faces)
    faces.run(&look)
    precondition(Face.seen(look.pose.view) == .front)
    faces.run(&look,V(-45,0,0),seconds:2) // top tipped away, the bottom faces you
    drags(faces.dragged(),0,-90,"bottom")
    precondition(Face.seen(look.pose.view) == .bottom,"bottom toward you shows \(Face.seen(look.pose.view))")
    precondition(near(look.pose.place(V(0,0,-1)),V(0,-1,0)),"the drawn stone does not show its bottom")
    faces.run(&look,V(45,0,0),seconds:2)
    faces.run(&look,V(45,0,0),seconds:2)
    drags(faces.dragged(),0,180,"top, from the bottom")
    precondition(Face.seen(look.pose.view) == .top)
    faces.run(&look,V(-45,0,0),seconds:2)
    faces.run(&look,V(0,0,90),seconds:2)
    drags(faces.dragged(),180,-90,"back, from the top")
    precondition(Face.seen(look.pose.view) == .back && near(look.pose.place(V(0,1,0)),V(0,-1,0)))
    faces.run(&look,V(0,0,-45),seconds:2)
    precondition(Face.seen(look.pose.view) == .left,"a counterclockwise quarter turn shows \(Face.seen(look.pose.view))")
    faces.run(&look,V(0,0,-45),seconds:2)
    faces.dragged()
    faces.run(&look,V(0,30,0),seconds:6) // rolled right over sideways: the same face, and a view cannot roll
    drags(faces.dragged(),0,0,"roll")

    // In SolidCraft, which starts from its front view, the model lies exactly as the stone does,
    // lean included, however fast the stone was flipped and however it was turned on the desk.
    for turned in [0.0,130] {
        var stone = Held(clockwise:turned)
        var air = Air(profile,pose:Pose(profile,heading:Heading(clockwise:turned,sense:-1)),bias:stone.bias,absolute:true)
        var solid = SolidView()
        show(&stone,&air,&solid,seconds:0.3)
        precondition(solid.angles == .zero,"turned before the front view was up")
        show(&stone,&air,&solid,seconds:3)
        precondition(solid.off(air.pose) < 1.5,"picked up \(turned) deg round: off by \(solid.off(air.pose))")
        // Leaning sideways rolls the view.
        show(&stone,&air,&solid,V(0,30,0))
        show(&stone,&air,&solid)
        precondition(solid.off(air.pose) < 1.5 && abs(solid.angles.z) > 20,"leaning: \(solid.angles)")
        show(&stone,&air,&solid,V(0,-30,0))
        // Flips faster than SolidCraft turns, over the top and under, and odd combinations.
        let moves: [(V,Double)] = [(V(-360,0,0),0.5),(V(360,0,0),0.5),(V(300,0,0),0.5),(V(0,0,200),1),(V(0,250,0),0.7),
                                   (V(90,90,0),1),(V(-70,40,150),1.3),(V(0,-200,80),0.9),(V(180,0,0),0.5),(V(0,0,400),0.4)]
        for (i,(spin,time)) in moves.enumerated() {
            show(&stone,&air,&solid,spin,seconds:time)
            show(&stone,&air,&solid,seconds:5)
            precondition(solid.off(air.pose) < 1.5,"after move \(i): off by \(solid.off(air.pose)), view \(solid.angles)")
        }
        // Lying on each side in turn, exactly, including straight down on the top and the sole.
        for spin in [V(90,0,0),V(90,0,0),V(90,0,0),V(0,90,0),V(0,0,90),V(-90,0,0),V(0,-90,0)] {
            show(&stone,&air,&solid,spin)
            show(&stone,&air,&solid,seconds:5)
            precondition(solid.off(air.pose) < 1.5,"after a quarter turn \(spin): off by \(solid.off(air.pose)), view \(solid.angles)")
            let rest = solid.angles
            show(&stone,&air,&solid,seconds:2)
            precondition(solid.angles == rest,"the view moves while the stone lies still")
        }
    }

    // Going slowly over the top, and resting there, the view stays with the stone: it does not spin
    // while the turning and the rolling trade places.
    for (tilted,turnedBy) in [(8.0,5.0),(-8,5),(8,-12),(-15,-7),(0,0)] {
        for over in [1.0,-1] {
            var stone = Held()
            var air = Air(profile,pose:Pose(profile,heading:Heading()),bias:stone.bias,absolute:true)
            var solid = SolidView()
            show(&stone,&air,&solid)
            show(&stone,&air,&solid,V(0,tilted,0))
            show(&stone,&air,&solid,V(0,0,turnedBy))
            show(&stone,&air,&solid,V(60*over,0,0))
            show(&stone,&air,&solid,seconds:2)
            var worst = 0.0
            for spin in [V(20*over,0,0),V(20*over,0,0),V(20*over,0,0),.zero,V(0,3,3),V(0,-3,-3),V(-20*over,0,0),V(-20*over,0,0),V(-20*over,0,0)] {
                for _ in 0..<104 {
                    show(&stone,&air,&solid,spin,seconds:1.0/104)
                    worst = max(worst,solid.off(air.pose))
                }
            }
            precondition(worst < 25,"going over the \(over > 0 ? "top" : "sole"), lean \(tilted), turn \(turnedBy): the view strayed \(worst)")
        }
    }

    // Resting looking straight down on the top or up at the sole, however it was turned.
    for degrees in stride(from:0.0,to:360,by:37) {
        for over in [1.0,-1] {
            var stone = Held(clockwise:degrees)
            var air = Air(profile,pose:Pose(profile,heading:Heading(clockwise:degrees,sense:-1)),bias:stone.bias,absolute:true)
            var solid = SolidView()
            show(&stone,&air,&solid,seconds:5)
            show(&stone,&air,&solid,V(90*over,0,0))
            show(&stone,&air,&solid,seconds:5)
            precondition(solid.off(air.pose) < 1.5,"straight \(over > 0 ? "down" : "up"), turned \(degrees): off by \(solid.off(air.pose))")
        }
    }

    // Tilting on the desk never asks SolidCraft for more than it takes, and keeps the direction.
    let fast = Air.within(SIMD2(4.6,-2.3),dt:0.01)
    precondition(abs(fast.x-2.4) < 1e-9 && abs(fast.y+1.2) < 1e-9,"capped to \(fast)")
    precondition(Air.within(SIMD2(1,-0.5),dt:0.01) == SIMD2(1,-0.5))

    // Tumble it and bring it back, by the same way or another, and the view is where it was.
    var tumbled = Held()
    var view = start(tumbled)
    tumbled.run(&view)
    let level = (tumbled.right,tumbled.ahead,tumbled.up)
    let moves = [V(70,0,0),V(0,0,100),V(0,60,0),V(-40,0,30),V(20,-50,-70)]
    for move in moves { tumbled.run(&view,move) }
    for move in moves.reversed() { tumbled.run(&view,-move) }
    tumbled.run(&view)
    drags(tumbled.dragged(),0,0,"tumbling and undoing it")
    for move in moves { tumbled.run(&view,move) }
    tumbled.goBack(&view,to:level)
    tumbled.run(&view)
    drags(tumbled.dragged(),0,0,"tumbling and going straight back")

    // Where the view has no roll, speed scales it; past straight up it stops, and it still returns.
    var double = Held()
    double.speed = 2
    var quick = start(double)
    double.run(&quick)
    double.run(&quick,V(0,0,45))
    drags(double.dragged(),90,0,"double speed")
    double.run(&quick,V(60,0,0))
    drags(double.dragged(),0,90,"double speed past the top")
    double.run(&quick,V(-60,0,0))
    drags(double.dragged(),0,-90,"back from past the top")

    var still = Held()
    var drifting = Air(profile,pose:Pose(profile,heading:Heading()),bias:still.bias-V(0,0,1.2))
    still.run(&drifting,seconds:10)
    drags(still.dragged(),0,0,"drift under the noise floor")
    precondition(abs(drifting.pose.heading.turned) < 1,"drift turned the desk directions by \(drifting.pose.heading.turned)")

    // Gravity puts the vertical right again if some rotation was missed.
    var lost = Held()
    var blind = start(lost)
    lost.run(&blind)
    let missed = simd_quatd(angle:30*radians,axis:lost.right)
    lost.ahead = missed.act(lost.ahead); lost.up = missed.act(lost.up) // top tipped away, unseen
    lost.events.removeAll()
    lost.run(&blind,seconds:4)
    drags(lost.dragged(),0,-30,"after 30 degrees went unseen")

    // The view holds still while the button is down, so a press does not shake it,
    // and shows the stone again when it is let go.
    var stone = Held()
    var air = start(stone)
    stone.run(&air)
    stone.dragged()
    stone.down = true; stone.run(&air,V(0,0,90))
    precondition(stone.holds == 0,"a hold while turning the stone opened the menu")
    drags(stone.dragged(),0,0,"turning with the button held")
    stone.down = false; stone.run(&air)
    precondition(!air.landing,"a long turning press ended the flight")
    drags(stone.dragged(),90,0,"after letting go")

    // A hold says so once, while the button is still down.
    stone.press(&air,seconds:1.5)
    precondition(stone.holds == 1 && !air.landing,"a still hold: \(stone.holds)")
    stone.events.removeAll()

    // With the menu open, tipping the stone picks, from however it is held, and the view holds still.
    stone.run(&air,V(-40,0,0),seconds:2) // bottom toward you
    stone.dragged()
    air.openMenu()
    stone.run(&air,V(-30,0,0),seconds:0.5)
    precondition(air.tilt.y > 0.3 && abs(air.tilt.x) < 0.1,"tipped away: \(air.tilt)")
    stone.run(&air,V(30,0,0),seconds:0.5)
    stone.run(&air,V(0,30,0),seconds:0.5)
    precondition(air.tilt.x > 0.3 && abs(air.tilt.y) < 0.1,"tipped right: \(air.tilt)")
    drags(stone.dragged(),0,0,"with the menu open")
    stone.press(&air,seconds:0.2)
    precondition(stone.clicks.count == 1 && stone.clicks[0] < 0.6 && !air.landing,"a click with the menu open")
    stone.events.removeAll()
    stone.press(&air,seconds:1)
    precondition(stone.holds == 1,"a hold with the menu open")
    stone.run(&air,V(0,-30,0),seconds:0.5)
    air.closeMenu()
    precondition(air.tilt == .zero)
    stone.events.removeAll()

    // A click jolts a held stone and still counts as a click; a quick regrip does not.
    var jolted = air, hand = stone
    hand.press(&jolted,seconds:0.15,V(80,0,0))
    precondition(jolted.landing,"a click that jolted the stone 12 degrees was lost")
    jolted = air; hand = stone
    hand.press(&jolted,seconds:0.4,V(0,0,90))
    precondition(!jolted.landing,"a quick regrip was taken as a click")

    // A click sends it back: nothing moves, and it is down only once it rests on the desk.
    var down = Held()
    var landing = start(down)
    down.run(&landing)
    down.press(&landing,seconds:0.2)
    precondition(landing.landing,"a click did not end the flight")
    down.events.removeAll()
    down.run(&landing,V(0,0,60))
    precondition(!down.landed,"landed while turning")
    drags(down.dragged(),0,0,"turning on the way down")
    down.press(&landing,seconds:0.2)
    precondition(!landing.landing,"a second click did not pick it up again")
    down.run(&landing,V(30,0,0),seconds:2) // tipped 60 degrees
    down.press(&landing,seconds:0.2)
    down.events.removeAll()
    down.run(&landing,seconds:2)
    precondition(!down.landed,"landed while tipped 60 degrees in the hand")
    down.run(&landing,V(-30,0,0),seconds:2)
    down.run(&landing,seconds:1)
    precondition(down.landed,"never landed")
    // It was turned in the air, and a push to the desk's right must still read as right.
    let right = landing.pose.heading.straighten(down.right * -8,around:V(0,0,1),sense:-1)
    precondition(magnitude(right-V(8,0,0)) < 0.5,"after landing a push right reads \(right)")

    var app = start(Held())
    app.land()
    precondition(app.landing)

    // A stone in a 3D app has two gestures: a click lifts it, a hold opens the menu.
    var cad = Context.cad.defaults
    precondition([0.2,1,2].map { cad.press($0,lifts:false) } == [.menu,.act,.act],"desk gestures")
    precondition([0.2,1,2].map { cad.press($0,lifts:true) } == [.lift,.menu,.menu],"3D gestures")
    cad.tapCycles = false
    precondition([0.2,1,2].map { cad.press($0,lifts:false) } == [.act,.menu,.menu],"desk gestures, swapped profile")
    precondition([0.2,1,2].map { cad.press($0,lifts:true) } == [.lift,.menu,.menu],"3D gestures, swapped profile")
    print("PASS flight: pose to view, any sensor signs, faces, return, speed, drift, gravity, menu in the air, click out and back")
}
