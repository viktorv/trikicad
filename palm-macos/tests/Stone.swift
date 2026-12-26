import Foundation
import simd

/// Sends Motion the samples a PALM D stone would: pushes are given in desk directions,
/// and the sensor turns together with the stone.
struct Rig {
    let up = V(0,0,1), bias = V(1,0,-0.5)
    /// Sign of the gyro rate during a clockwise turn.
    var sense = -1.0
    var motion = Motion(), heading = Heading(), time = 0.0
    var turned = 0.0 // real clockwise angle of the stone, degrees

    /// `tilt` is a lean in desk coordinates: x right, y toward the screen, length in degrees.
    @discardableResult
    mutating func run(_ tilt: V = .zero, spin: Double = 0, count: Int = 130) -> [Reading] {
        var out = [Reading]()
        for _ in 0..<count {
            time += 1.0/104
            turned += spin/104
            let lean = magnitude(tilt)
            let direction = lean > 0 ? simd_quatd(angle:turned*radians,axis:up).act(tilt/lean) : .zero
            let g = up*cos(lean*radians)+direction*sin(lean*radians)
            if let r = motion.update(Sample(gyro:bias+up*(sense*spin),acceleration:g,held:false),at:time) {
                heading.add(rate:r.yaw,period:1.0/104,noise:2)
                out.append(r)
            }
        }
        return out
    }

    /// The five calibration steps, leaving the stone turned as the clockwise step left it.
    mutating func calibrate(palm: V, push: Double = 8) throws -> Alignment {
        var wizard = Wizard(stone:true)
        func record(_ readings: [Reading]) throws {
            try wizard.record(Array(readings.suffix(80)),normal:motion.normal!,heading:heading)
        }
        run()
        try record(run())
        try record(run(V(push,0,0)))
        try record(run(V(0,push,0)))
        run()
        try wizard.record(run(spin:25),normal:motion.normal!,heading:heading)
        run()
        try record(run(palm))
        precondition(wizard.done, "stone calibration has five steps")
        return wizard.draft
    }

    /// What the app would steer with while the stone is held at `tilt`.
    mutating func steer(_ tilt: V, _ a: Alignment) -> SIMD2<Double> {
        let r = run(tilt).last!
        let level = heading.straighten(r.tilt,around:motion.normal!,sense:a.clockwise)
        return a.axes(level,dead:max(a.rest,1.5))
    }
}

func near(_ v: SIMD2<Double>,_ x: Double,_ y: Double) -> Bool { abs(v.x-x) < 0.06 && abs(v.y-y) < 0.06 }

/// The two printed shapes, from the calculated numbers: the working lean, the leans a resting
/// palm causes, and how far each stone can roll.
func bothShapes() throws {
    for shape in [(name:"v1",push:7.0,palms:[2.0,5],roll:14.0), (name:"v2",push:10.0,palms:[4.0,10],roll:20.0)] {
        for lean in shape.palms {
            let what = "\(shape.name), palm \(lean)"
            let palm = V(0,-lean,0)
            var rig = Rig()
            let a: Alignment
            do { a = try rig.calibrate(palm:palm,push:shape.push) }
            catch { preconditionFailure("\(what): calibration refused: \(error.localizedDescription)") }
            func check(_ tilt: V,_ x: Double,_ y: Double,_ doing: String) {
                rig.run()
                let out = rig.steer(tilt,a)
                precondition(near(out,x,y), "\(what): \(doing) reads \(out)")
            }
            check(palm,0,0,"resting")
            check(.zero,0,0,"lifted hand")
            check(palm*1.3,0,0,"a heavier hand")
            check(V(0,shape.push,0),0,1,"full push away")
            check(palm+V(shape.push,0,0),1,0,"full push right with the palm down")
            check(V(0,-(shape.roll-1),0),0,-1,"rolling almost all the way back")

            // "Zero" pressed with the hand on the stone keeps the calibrated flat.
            var again = Rig()
            again.motion.flat = a.normal; again.motion.reach = a.reach
            again.run(palm)
            precondition(angle(again.motion.normal!,a.normal) < 0.01, "\(what): the palm became the zero")
        }
    }
    // Version 1 is stiff, so a 3.5 degree push is enough to calibrate a stone, though not a puck.
    var stiff = Rig()
    do { _ = try stiff.calibrate(palm:V(0,-2,0),push:3.5) }
    catch { preconditionFailure("a 3.5 degree stone calibration was refused: \(error.localizedDescription)") }
    var puck = Wizard()
    puck.step = 1
    let small = [Reading](repeating:Reading(tilt:V(3.5,0,0)),count:20)
    do { try puck.record(small,normal:V(0,0,1)); preconditionFailure("a 3.5 degree puck tilt was accepted") }
    catch is CalError {}
}

func stoneTests() throws {
    // Turning the whole stone must not turn the directions.
    for sense in [-1.0,1.0] {
        var rig = Rig(); rig.sense = sense
        let a = try rig.calibrate(palm:.zero)
        rig.run(spin:45,count:208) // another 90 degrees
        precondition(rig.turned > 110, "the rig should have turned the stone")
        let right = rig.steer(V(8,0,0),a)
        precondition(near(right,1,0), "right after turning reads \(right)")
        rig.run()
        let away = rig.steer(V(0,8,0),a)
        precondition(near(away,0,1), "forward after turning reads \(away)")
    }
    // Slow drift is not a turn.
    var still = Heading()
    for _ in 0..<1040 { still.add(rate:1.5,period:1.0/104,noise:2) }
    precondition(still.turned == 0, "drift below the noise floor was counted")

    // A palm resting on the tail leans the stone toward the user; neither that nor lifting it steers.
    var rig = Rig()
    let palm = V(0,-3,0)
    let a = try rig.calibrate(palm:palm)
    rig.run()
    let resting = rig.steer(palm,a)
    precondition(resting == .zero, "resting palm steers \(resting)")
    rig.run()
    let lifted = rig.steer(.zero,a)
    precondition(lifted == .zero, "lifted palm steers \(lifted)")
    let forward = rig.steer(V(0,8,0),a)
    precondition(near(forward,0,1), "push away reads \(forward)")
    let back = rig.steer(V(0,-9,0),a)
    precondition(near(back,0,-1), "full speed back should come soon after the calibrated tilt, got \(back)")
    let gentle = rig.steer(V(0,-4,0),a)
    precondition(gentle == .zero, "one degree past the palm is inside the dead zone, got \(gentle)")
    let sideways = rig.steer(palm+V(8,0,0),a)
    precondition(near(sideways,1,0), "push right with the palm down reads \(sideways)")
    var heavy = Rig()
    do { _ = try heavy.calibrate(palm:V(0,-16,0)); preconditionFailure("a 16 degree palm was accepted") }
    catch is CalError {}
    try bothShapes()

    // The lean is saved with the profile; profiles saved before it still load.
    let saved = try JSONEncoder().encode(a)
    let loaded = try JSONDecoder().decode(Alignment.self,from:saved)
    precondition(loaded.valid() && magnitude((loaded.lean ?? .zero)-(a.lean ?? .zero)) < 1e-9)
    precondition(abs(magnitude(loaded.lean ?? .zero)-3) < 0.2, "lean saved as \(String(describing:loaded.lean))")
    var older = try JSONSerialization.jsonObject(with:saved) as! [String:Any]
    older["lean"] = nil
    let old = try JSONDecoder().decode(Alignment.self,from:JSONSerialization.data(withJSONObject:older))
    precondition(old.lean == nil && old.valid())

    // A zero taken under a palm keeps the calibrated flat, also after a gap in the stream.
    func zero(_ lean: V) -> V {
        var r = Rig(); r.motion.flat = V(0,0,1); r.run(lean)
        r.time += 1; r.run(lean,count:5)
        r.run(lean)
        return r.motion.normal!
    }
    precondition(angle(zero(V(0,-3,0)),V(0,0,1)) < 0.01, "a leaning stone became the new zero")
    precondition(abs(angle(zero(V(0,-1,0)),V(0,0,1))-1) < 0.01, "a slightly sloped desk should be measured")
    precondition(abs(angle(zero(V(0,-12,0)),V(0,0,1))-12) < 0.01, "a moved board must not be hidden")

    // Holding the button while turning the stone back swallows that click only.
    var clutch = Clutch()
    for _ in 0..<50 { precondition(!clutch.swallows(held:true,turned:-0.5,click:false)) }
    precondition(clutch.swallows(held:false,turned:0,click:true), "a turn with the button held still acted")
    precondition(!clutch.swallows(held:true,turned:0,click:false))
    precondition(!clutch.swallows(held:false,turned:0,click:true), "a plain click was swallowed")
    for step in [5.0,5,-5,-5] { _ = clutch.swallows(held:true,turned:step,click:false) }
    precondition(!clutch.swallows(held:false,turned:0,click:true), "a wiggle is not a turn")
    for _ in 0..<50 { _ = clutch.swallows(held:false,turned:1,click:false) }
    precondition(!clutch.swallows(held:false,turned:0,click:true), "turning without the button counted")

    // Commands arm after a moment in neutral, and a long wait is reported once.
    var arming = Arming()
    precondition(!arming.update(neutral:false,at:10) && !arming.armed)
    precondition(!arming.update(neutral:false,at:11))
    precondition(!arming.update(neutral:false,at:12.5), "reported a wait of under 3 s")
    precondition(arming.update(neutral:false,at:13.5), "a long wait was not reported")
    precondition(!arming.update(neutral:false,at:16), "the wait was reported twice")
    precondition(!arming.update(neutral:true,at:17) && !arming.armed)
    precondition(!arming.update(neutral:true,at:17.2) && arming.armed)
    // After the user's own click the wait is not announced at all.
    var quiet = Arming(announces:false)
    precondition(!quiet.update(neutral:false,at:0) && !quiet.update(neutral:false,at:60))
    // A hand resting on the control trembles; that still counts as neutral.
    precondition(Arming.neutral(.zero,turn:0) && Arming.neutral(SIMD2(0.02,-0.02),turn:3))
    precondition(!Arming.neutral(SIMD2(0.2,0),turn:0) && !Arming.neutral(.zero,turn:20))

    // A jolt spoils single readings; only a longer loss of them counts.
    var dropout = Dropout()
    precondition(dropout.lasts(at:5), "no reading yet is a loss")
    dropout.seen(at:5)
    precondition(!dropout.lasts(at:5.2) && dropout.lasts(at:5.4))

    // Turning zooms while panning too, not only while orbiting.
    precondition(Tool.allCases.filter(\.zoomsOnTurn) == [.orbit,.pan])

    // Bluetooth bursts must not change the measured sample period.
    for rate in [104.0,52] {
        var clock = SampleClock(), period = 0.0
        for packet in 1...400 {
            let late = [0.0,0.028,0.001][packet%3]
            period = clock.period(adding:3,at:Double(packet)*3/rate+late)
        }
        precondition(abs(period*rate-1) < 0.01, "period \(period) for \(rate) Hz")
    }
    // Tipping a stone away lifts the palm behind it, so full speed can come at a smaller tilt
    // there than the calibrated one. Nothing else changes.
    do {
        var rig = Rig()
        let a = try rig.calibrate(palm:V(0,-0.2,0),push:10)
        func steer(_ tilt: V,_ full: Double?) -> SIMD2<Double> {
            rig.run()
            let r = rig.run(tilt).last!
            return a.axes(rig.heading.straighten(r.tilt,around:rig.motion.normal!,sense:a.clockwise),dead:1.5,push:full)
        }
        precondition(near(steer(V(0,4,0),4),0,1),"full speed away at 4 degrees reads \(steer(V(0,4,0),4))")
        precondition(steer(V(0,4,0),nil).y < 0.2)
        precondition(steer(V(0,1.3,0),4) == .zero,"the neutral zone moved")
        precondition(steer(V(0,2.5,0),4).y > steer(V(0,2.5,0),nil).y && steer(V(0,2.5,0),4).y < 0.6)
        for tilt in [V(10,0,0),V(-10,0,0),V(0,-6,0),V(7,-4,0)] {
            precondition(simd_length(steer(tilt,4)-steer(tilt,nil)) < 1e-6,"\(tilt) changed to \(steer(tilt,4))")
        }
        for tilt in [V(8,1,0),V(5,3,0),V(-6,2,0)] { // the direction stays, only the speed comes sooner
            let short = steer(tilt,4), long = steer(tilt,nil)
            precondition(abs(atan2(short.y,short.x)-atan2(long.y,long.x)) < 0.01 && simd_length(short) >= simd_length(long),"\(tilt): \(long) became \(short)")
        }
        precondition(simd_length(steer(V(0,6,0),12)-steer(V(0,6,0),nil)) < 1e-6,"a longer travel than calibrated")
        // A hand trembling by a degree on a stone that lies flat steers nothing.
        rig.run()
        for i in 0..<400 {
            let shake = 1.2*sin(2 * .pi*9*Double(i)/104)
            for r in rig.run(V(shake*0.5,shake,0),count:1) {
                let level = rig.heading.straighten(r.tilt,around:rig.motion.normal!,sense:a.clockwise)
                precondition(a.axes(level,dead:1.5,push:4) == .zero,"tremor steers at \(i)")
            }
        }
    }
    print("PASS stone: heading, palm lean, flat zero, clutch, arming, sample clock")
}
