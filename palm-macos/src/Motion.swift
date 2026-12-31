import Foundation
import simd

typealias V = SIMD3<Double>
let radians = Double.pi / 180
func magnitude(_ v: V) -> Double { simd_length(v) }
func angle(_ a: V, _ b: V) -> Double { acos(min(1,max(-1,simd_dot(a,b)))) / radians }

struct Sample {
    let gyro: V
    let acceleration: V
    let held: Bool
}

struct Decoder {
    var bytes = [UInt8]()
    mutating func feed(_ data: Data) -> [Sample] {
        bytes.append(contentsOf: data)
        var samples = [Sample]()
        while bytes.count >= 2 {
            guard bytes[0] == 0x22, bytes[1] < 2 else { bytes.removeFirst(); continue }
            guard bytes.count >= 14 else { break }
            func word(_ i: Int) -> Double {
                Double(Int16(bitPattern: UInt16(bytes[i]) | UInt16(bytes[i+1]) << 8))
            }
            samples.append(Sample(gyro: V(word(2),word(4),word(6))/14.286,
                                  acceleration: V(word(8),word(10),word(12))/2048,
                                  held: bytes[1] == 1))
            bytes.removeFirst(14)
        }
        return samples
    }
}

/// Triki's battery, read as the standard Bluetooth battery level: one byte, 0 to 100.
/// Why PALM should let go of the Triki it holds and look for it again, if at all.
enum Watchdog {
    static func lapse(held:Bool,taken:Double,last:Double,now:Double)->String? {
        guard held else { return nil } // looking for Triki has no time limit
        if last == 0 { return now-taken > 18 ? "No data. Check the battery and close other drivers" : nil }
        return now-last > 5 ? "Connection lost" : nil
    }
}
/// Letting Triki sleep: after the stone has lain untouched PALM lets go of it. Triki goes on
/// advertising for some minutes, so it is taken back only once it has been silent and speaks again,
/// as it does when the button wakes it.
struct Nap {
    static let after = 600.0    // untouched this long, in seconds
    static let silence = 15.0   // not heard this long, Triki is asleep
    private(set) var asleep = false
    private var stirred = 0.0, read = -1e9, heard = 0.0

    /// One reading while connected. True when it is time to let go.
    mutating func untouched(_ s:Sample,at t:Double)->Bool {
        if t-read > 5 || s.held || magnitude(s.gyro) > 6 { stirred = t }
        read = t
        return t-stirred >= Self.after
    }
    mutating func sleep(at t:Double) { asleep = true; heard = t }
    /// The user asked to connect.
    mutating func wake() { asleep = false }
    /// Triki was heard advertising. True if it should be connected to.
    mutating func advertised(at t:Double)->Bool {
        let quiet = t-heard > Self.silence
        heard = t
        if quiet { asleep = false }
        return !asleep
    }
}
enum Battery {
    /// nil for what is not a level. A running Triki at zero is a service that measures nothing.
    static func level(_ data: Data) -> Int? {
        guard data.count == 1, let value = data.first, (1...100).contains(value) else { return nil }
        return Int(value)
    }
    static func symbol(_ level: Int) -> String {
        "battery."+(level > 87 ? "100" : level > 62 ? "75" : level > 37 ? "50" : level > 12 ? "25" : "0")+"percent"
    }
}

struct Alignment: Codable {
    var normal: V
    var right: V
    var forward: V
    var clockwise: Double
    var noise: Double
    var rest: Double
    /// How far a resting palm leans a PALM D stone. Profiles without it have no palm step.
    var lean: V?
    /// How far from the calibrated flat a new zero can be and still be a hand on the stone.
    var reach: Double { max(9,magnitude(lean ?? .zero)+5) }
    func valid() -> Bool {
        let a = magnitude(right), b = magnitude(forward)
        let least = lean == nil ? 4.0 : 3.0 // a stone is harder to hold tilted than a puck
        return abs(magnitude(normal)-1) < 0.001 && (least...31).contains(a) && (least...31).contains(b)
            && abs(simd_dot(right,forward)) < 0.74*a*b && abs(clockwise) == 1
            && (0.8...4).contains(rest) && (1...15).contains(noise) && magnitude(lean ?? .zero) <= 15
    }
    func axes(_ tilt: V, dead: Double, push full: Double? = nil) -> SIMD2<Double> {
        // Everything between flat and the lean of a resting palm is neutral, and a fifth beyond,
        // because a hand does not press the same every time.
        let palm = (lean ?? .zero)*1.2
        let palmSquared = simd_dot(palm,palm)
        let share = palmSquared > 0 ? max(0,min(1,simd_dot(tilt,palm)/palmSquared)) : 0
        let push = tilt - palm*share
        let r = simd_dot(right,right), f = simd_dot(forward,forward)
        let cross = simd_dot(right,forward)
        let det = r*f-cross*cross
        let a = simd_dot(push,right), b = simd_dot(push,forward)
        let vector = SIMD2((a*f-b*cross)/det, (b*r-a*cross)/det)
        let radius = simd_length(vector), length = magnitude(push)
        guard radius > 0, length > dead else { return .zero }
        // Toward the palm the travel starts later, so full speed still comes at the calibrated
        // tilt, as long as that leaves at least half of the usual travel.
        // Away from the user, full speed can come sooner than at the calibrated tilt: tipping a
        // stone that way lifts the palm behind it. The direction and the neutral zone stay.
        let sooner = full.map { max(1,magnitude(forward)/$0) } ?? 1
        let travel = length/simd_length(SIMD2(vector.x,vector.y > 0 ? vector.y*sooner : vector.y))-dead
        let carried = max(0,simd_dot(palm,push)/length)
        let gain = pow(min(1,(length-dead)/max(0.5,travel-min(carried,travel/2))),1.65)
        return vector / radius * gain
    }
}

struct Reading {
    var tilt: V = .zero
    var twist = 0.0
    var dt = 0.0
    var held = false
    var click: Double?
    /// Unfiltered rotation about the vertical, for adding up how far the stone has turned.
    var yaw = 0.0
}

struct Motion {
    var normal: V?
    /// The calibrated flat of a stone. A zero taken while a palm leans it keeps this instead.
    var flat: V?
    var reach = 9.0
    private var gravity = V.zero
    private(set) var bias = V.zero
    private var restSamples = [(Double,V,V)]()
    private var last: Double?
    private var filtered = 0.0
    private var rawPress = false
    private var changed = 0.0
    private var stable = false
    private var pressed: Double?
    mutating func update(_ s: Sample, at time: Double) -> Reading? {
        let elapsed = time - (last ?? time)
        if elapsed > 0.3 { var fresh = Motion(); fresh.flat = flat; fresh.reach = reach; self = fresh }
        last = time
        guard (0.8...1.2).contains(magnitude(s.acceleration)) else {
            restSamples.removeAll()
            return nil
        }
        let g = simd_normalize(s.acceleration)
        guard let n = normal else {
            if s.held || magnitude(s.gyro) > 9 { restSamples.removeAll(); return nil }
            if let first = restSamples.first, angle(g,first.1) > 1.5 { restSamples.removeAll() }
            restSamples.append((time,g,s.gyro))
            guard restSamples.count >= 20, time-restSamples[0].0 >= 1 else { return nil }
            gravity = simd_normalize(restSamples.reduce(V.zero) { $0 + $1.1 })
            normal = gravity
            // Further than a hand can lean the stone, the board itself has moved, and that must show.
            if let flat, (1.5..<reach).contains(angle(gravity,flat)) { normal = flat }
            bias = restSamples.reduce(V.zero) { $0 + $1.2 } / Double(restSamples.count)
            restSamples.removeAll()
            return nil
        }
        let dt = min(0.06,max(0,elapsed))
        gravity = simd_normalize(gravity+(g-gravity)*(1-exp(-dt/0.075)))
        filtered += (simd_dot(s.gyro-bias,gravity)-filtered)*(1-exp(-dt/0.055))
        var click: Double?
        if s.held != rawPress { changed = time; rawPress = s.held }
        if rawPress != stable && time-changed >= 0.03 {
            stable = rawPress
            if stable { pressed = changed }
            else if let start = pressed { click = changed-start; pressed = nil }
        }
        let tangent = gravity - simd_dot(gravity,n)*n
        let tilt = magnitude(tangent) > 1e-8 ? simd_normalize(tangent)*angle(n,gravity) : V.zero
        guard simd_dot(gravity,n) > 0.55 else { return nil }
        return Reading(tilt:tilt,twist:filtered,dt:dt,held:stable || rawPress,click:click,yaw:simd_dot(s.gyro-bias,gravity))
    }
}

struct CalError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Wizard {
    private static let puckHints = [
        "Put the puck on the desk and let go. Record one second of rest.",
        "Tilt the right edge down 10–17°. Hold it and press Record.",
        "Raise the near edge. Hold the tilt toward the screen and press Record.",
        "Return to level. Press Record and turn the puck clockwise smoothly, 30–45°."
    ]
    private static let stoneHints = [
        "Point the stone's nose at the screen and take your hand away. Record one second of rest.",
        "Without your palm, press the right side with a finger, tipping as you will in use (7–10°). Hold and press Record.",
        "The same without your palm: press the far edge, toward the screen. Hold and press Record.",
        "Let go of the stone. Press Record and turn it clockwise smoothly, 30–45°.",
        "Point the nose at the screen, rest your palm as in use and don't steer. Press Record."
    ]
    var stone: Bool
    var step = 0
    var draft = Alignment(normal:.zero,right:.zero,forward:.zero,clockwise:1,noise:2,rest:1)
    private var rightTurn = Heading(), forwardTurn = Heading()
    init(stone: Bool = false) { self.stone = stone; if stone { draft.lean = .zero } } // marks a stone profile
    var steps: [String] { ["Rest","Right","Away","Clockwise"]+(stone ? ["Palm"] : []) }
    var hint: String { (stone ? Self.stoneHints : Self.puckHints)[step] }
    var done: Bool { step == steps.count }
    mutating func record(_ readings:[Reading], normal:V, heading: Heading = Heading()) throws {
        guard readings.count >= 15, !readings.contains(where: { $0.held }) else {
            throw CalError("Check the connection and release the Triki button. Record again.")
        }
        let avg = readings.reduce(V.zero) { $0 + $1.tilt } / Double(readings.count)
        let steady = readings.allSatisfy { magnitude($0.tilt-avg) < 2.4 }
        switch step {
        case 0:
            let peak = readings.map { magnitude($0.tilt) }.max()!
            let drift = readings.map { abs($0.twist) }.max()!
            guard peak < 3, drift < 9 else { throw CalError((stone ? "The stone moved." : "The puck moved.")+" Set zero and try again.") }
            draft.normal = normal
            draft.rest = max(1.0,peak+0.6)
            draft.noise = max(2,drift+1.5)
        case 1,2:
            let least = stone ? 3.0 : 4.0
            guard (least...30).contains(magnitude(avg)), steady else {
                throw CalError("Hold a tilt of \(Int(least))–30° still for the whole second.")
            }
            if step == 1 { draft.right = avg; rightTurn = heading }
            else {
                draft.forward = avg; forwardTurn = heading
                guard draft.valid() else { throw CalError("The two directions are too close. Tilt straight toward the screen.") }
            }
        case 3:
            let net = readings.reduce(0.0) { $0+$1.twist*$1.dt }
            let total = readings.reduce(0.0) { $0+abs($1.twist)*$1.dt }
            guard abs(net) > 9, abs(net) > 0.8*total else { throw CalError("Turn clockwise while recording, without turning back.") }
            draft.clockwise = net > 0 ? 1 : -1
            // The sense of rotation is known now, so express both directions as they were at zero.
            draft.right = rightTurn.straighten(draft.right,around:draft.normal,sense:draft.clockwise)
            draft.forward = forwardTurn.straighten(draft.forward,around:draft.normal,sense:draft.clockwise)
        case 4 where stone:
            guard magnitude(avg) <= 14, steady else {
                throw CalError("Your palm leans the stone too much, or it rocks. Rest it more lightly and hold still.")
            }
            draft.lean = heading.straighten(avg,around:draft.normal,sense:draft.clockwise)
        default: throw CalError("Start the calibration again.")
        }
        step += 1
    }
}

/// How far a stone has been turned on the desk since its nose last faced the screen.
struct Heading {
    /// Degrees, in the sensor's own sense of rotation.
    private(set) var turned = 0.0
    init() {}
    /// `sense` is the calibrated sign of a clockwise turn.
    init(clockwise degrees: Double, sense: Double) { turned = degrees*sense }
    /// Adds one sensor sample and returns what it added. Drift below the noise floor is ignored.
    @discardableResult
    mutating func add(rate: Double, period: Double, noise: Double) -> Double {
        guard abs(rate) > noise else { return 0 }
        turned += rate*period
        return rate*period
    }
    /// Takes the turn out of a tilt, so that right stays right on the screen.
    /// `sense` is the calibrated sign of a clockwise turn.
    func straighten(_ tilt: V, around normal: V, sense: Double) -> V {
        simd_quatd(angle:-sense*turned*radians,axis:normal).act(tilt)
    }
}

/// Holding the button while turning a stone sets it straight without zooming,
/// so the release that ends such a turn must not act.
struct Clutch {
    private(set) var turned = 0.0
    mutating func swallows(held: Bool, turned degrees: Double, click: Bool) -> Bool {
        if held { turned += degrees; return false }
        defer { turned = 0 }
        return click && abs(turned) > 8
    }
}

/// A jolt, a click included, can spoil single readings. Only a longer loss of them counts.
struct Dropout {
    private var good: Double?
    mutating func seen(at time: Double) { good = time }
    func lasts(at time: Double) -> Bool { time-(good ?? -.infinity) > 0.3 }
}

/// Commands stay off until the control has rested in neutral for a moment.
struct Arming {
    /// Whether a long wait is worth saying. Not after the user's own click.
    private let announces: Bool
    init(announces: Bool = true) { self.announces = announces }
    /// A hand resting on the control trembles, so neutral allows a little movement.
    static func neutral(_ axes: SIMD2<Double>, turn: Double) -> Bool { simd_length(axes) < 0.05 && abs(turn) < 5 }
    private(set) var armed = false
    private var calm: Double?
    private var blocked: Double?
    private var told = false
    /// True once, when the wait for neutral has gone on long enough to say so.
    mutating func update(neutral: Bool, at time: Double) -> Bool {
        if neutral {
            let since = calm ?? time
            calm = since; blocked = nil
            armed = time-since > 0.16
            return false
        }
        calm = nil
        let since = blocked ?? time
        blocked = since
        guard announces, !told, time-since > 3 else { return false }
        told = true
        return true
    }
}

/// The sensor samples at a steady rate, about 104 Hz, but Bluetooth delivers samples in bursts.
/// The period is therefore measured over the whole stream, not between arrivals.
struct SampleClock {
    private var start: Double?
    private var count = 0
    mutating func period(adding samples: Int, at time: Double) -> Double {
        guard let first = start else { start = time; return 1.0/104 }
        count += samples
        let elapsed = time-first
        return elapsed > 5 ? min(1.0/40,max(1.0/250,elapsed/Double(count))) : 1.0/104
    }
}

struct Jog {
    var accumulated = 0.0
    var idle = 0.0
    mutating func frames(rate: Double, dt: Double, sensitivity: Double) -> Int {
        if rate == 0 {
            idle += dt
            if idle > 0.25 { accumulated = 0 }
            return 0
        }
        if rate*accumulated < 0 { accumulated = 0 }
        idle = 0
        accumulated += rate*dt*sensitivity/4
        let steps = max(-3,min(3,Int(accumulated)))
        accumulated -= Double(steps)
        return steps
    }
}
