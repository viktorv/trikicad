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
        for case .turn(let d) in events { sum += d }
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

/// What SolidCraft puts on the screen's right, up and toward the user for a yaw, pitch and roll,
/// as its camera builds them (version 0.70).
func camera(_ a: V) -> [V] {
    let back = V(-sin(a.x)*cos(a.y),-cos(a.x)*cos(a.y),sin(a.y))
    let flat = V(cos(a.x),-sin(a.x),0), above = simd_cross(back,flat)
    return [flat*cos(a.z)+above*sin(a.z), above*cos(a.z)-flat*sin(a.z), back]
}

/// How far the model SolidCraft shows is from the stone as the user sees it, degrees.
func off(_ view: V,_ pose: Pose) -> Double {
    let screen = camera(view)
    return [V(1,0,0),V(0,1,0),V(0,0,1)].map { point in
        let stone = pose.place(point) // on the screen: right is x, up is z, toward the user is -y
        return angle(V(simd_dot(point,screen[0]),simd_dot(point,screen[1]),simd_dot(point,screen[2])),V(stone.x,stone.z,-stone.y))
    }.max()!
}

func looks(_ events: [Air.Event]) -> [V] { events.compactMap { if case .look(let a) = $0 { return a } else { return nil } } }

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

    // In SolidCraft the view is set outright, so the model lies as the stone does at every moment,
    // lean included, however fast or far the stone is turned, and however it was turned on the desk.
    for turned in [0.0,130] {
        var stone = Held(clockwise:turned)
        var air = Air(profile,pose:Pose(profile,heading:Heading(clockwise:turned,sense:-1)),bias:stone.bias,direct:true)
        stone.run(&air,seconds:0.05)
        precondition(!looks(stone.events).isEmpty && off(looks(stone.events).last!,air.pose) < 1,"at the lift the view is not the stone's")
        stone.run(&air)
        stone.events.removeAll()
        stone.run(&air)
        precondition(looks(stone.events).isEmpty,"the view moves while the stone lies still")
        let moves = [V(-360,0,0),V(0,0,200),V(0,250,0),V(90,90,0),V(-70,40,150),V(0,-200,80),V(180,0,0),V(0,0,400)]
        var shown = V.zero
        for spin in moves {
            for _ in 0..<60 {
                stone.events.removeAll()
                stone.run(&air,spin,seconds:1.0/104)
                if let view = looks(stone.events).last { shown = view }
                precondition(off(shown,air.pose) < 1,"while turning \(spin): off by \(off(shown,air.pose))")
                precondition(abs(shown.y) <= .pi/2 && abs(shown.z) <= .pi+1e-9,"SolidCraft refuses \(shown)")
            }
        }
        precondition(stone.events.allSatisfy { if case .turn = $0 { return false } else { return true } },"dragged as well as set")
        // Held still or landing, the view stays.
        stone.events.removeAll()
        stone.down = true; stone.run(&air,V(0,0,90))
        precondition(looks(stone.events).isEmpty,"the view moved with the button held")
        stone.down = false; stone.run(&air,seconds:0.1)
        precondition(off(looks(stone.events).last!,air.pose) < 1,"after letting go")
        air.land(); stone.events.removeAll(); stone.run(&air,V(0,0,90))
        precondition(looks(stone.events).isEmpty,"the view moved while landing")
    }

    // Straight down on the top and straight up at the sole, however it was turned, exactly.
    for degrees in stride(from:0.0,to:360,by:37) {
        for over in [1.0,-1] {
            let q = simd_quatd(angle:degrees*radians,axis:V(0,0,1)), tip = simd_quatd(angle:over*90*radians,axis:V(1,0,0))
            var pose = Pose(profile,heading:Heading())
            // Set the stone there by turning it: about the vertical, then toward the user.
            var stone = Held()
            var air = Air(profile,pose:pose,bias:stone.bias,direct:true)
            stone.run(&air)
            stone.run(&air,V(0,0,degrees),seconds:1)
            stone.run(&air,V(90*over,0,0),seconds:1)
            pose = air.pose
            precondition(off(looks(stone.events).last!,pose) < 1,"straight \(over > 0 ? "down" : "up"), turned \(degrees): off by \(off(looks(stone.events).last!,pose))")
            precondition(angle(pose.place(V(1,0,0)),tip.act(q.act(V(1,0,0)))) < 1)
        }
    }

    // A view command of its own, such as fitting the model, is left to finish.
    do {
        var stone = Held()
        var air = Air(profile,pose:Pose(profile,heading:Heading()),bias:stone.bias,direct:true)
        stone.run(&air)
        stone.events.removeAll()
        air.wait(until:stone.time+1.2)
        stone.run(&air,V(0,0,60),seconds:1.1)
        precondition(looks(stone.events).isEmpty,"turned while another view command was animating")
        stone.run(&air)
        precondition(off(looks(stone.events).last!,air.pose) < 1)
        air.wait(until:stone.time+1.2)
        stone.events.removeAll()
        stone.run(&air,seconds:1.1)
        precondition(looks(stone.events).isEmpty,"set while another view command was animating")
        stone.run(&air)
        precondition(!looks(stone.events).isEmpty,"after that command the view is left as it made it")
    }

    // Lifted and turned without a click, or flipped and put back, the stone's nose is still known,
    // so a push to the right still steers right.
    do {
        var carried = Held()
        var follower = start(carried)
        carried.run(&follower)
        carried.run(&follower,V(90,0,0)) // top toward you
        precondition(follower.pose.resting(within:9) == nil,"a stone held on end does not say where its nose is")
        carried.run(&follower,V(0,0,90))
        carried.run(&follower,V(0,-90,0)) // level again, turned a quarter counterclockwise
        carried.run(&follower,seconds:2)
        let nose = follower.pose.resting(within:9)!
        precondition(abs(nose.turned-90) < 1,"after carrying it round the nose reads \(nose.turned)")
        let push = nose.straighten(carried.right * -8,around:V(0,0,1),sense:-1)
        precondition(magnitude(push-V(8,0,0)) < 0.3,"a push right reads \(push)")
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
