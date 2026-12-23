import Foundation
import simd

/// How the stone lies now. It is kept as the desk's directions the way the sensor sees them,
/// from the sensor's rotation, with gravity putting the vertical right.
struct Pose {
    private(set) var right: V
    private(set) var up: V
    var ahead: V { simd_cross(up,right) }
    /// The same directions for a stone resting with its nose to the screen. They are the stone's own axes.
    private let stone: (right: V, ahead: V, up: V)
    private let noise: Double
    private let clockwise: Double
    /// -1 for a sensor that reads gravity pointing down.
    private let gravitySign: Double
    private var weighed = false

    init(_ profile: Alignment, heading: Heading) {
        // Right, forward and up make a right hand, which tells which way this sensor reads gravity.
        let sign = simd_dot(profile.normal,simd_cross(profile.right,profile.forward)) < 0 ? -1.0 : 1.0
        let top = profile.normal*sign
        // Pushing the right side down tips "up" to the left.
        let side = -simd_normalize(profile.right-profile.normal*simd_dot(profile.right,profile.normal))*sign
        stone = (side,simd_cross(top,side),top)
        noise = profile.noise
        clockwise = profile.clockwise
        gravitySign = sign
        up = top
        right = simd_quatd(angle:heading.turned*profile.clockwise*radians,axis:top).act(side)
    }
    /// Takes one sample and returns the rotation it showed, degrees per second in true handedness.
    /// Rotation below the noise floor is ignored.
    @discardableResult
    mutating func update(_ s: Sample, bias: V, period: Double) -> V {
        let strength = magnitude(s.acceleration)
        let gravity = s.acceleration/strength*gravitySign
        let weighable = (0.9...1.1).contains(strength) // only then is the reading mostly gravity
        if !weighed && weighable { up = gravity; weighed = true }
        // A sensor that calibrates the other way round reads its rotation mirrored.
        var spin = (s.gyro-bias) * (-clockwise*gravitySign)
        let rate = magnitude(spin)
        if rate > noise {
            let turn = simd_quatd(angle:-rate*period*radians,axis:spin/rate)
            up = turn.act(up); right = turn.act(right)
        } else { spin = .zero }
        if weighable { up = simd_normalize(up+(gravity-up)*(1-exp(-period/0.5))) }
        right = simd_normalize(right-up*simd_dot(right,up))
        return spin
    }
    /// Where a point of the stone is now: x to the desk's right, y toward the screen, z up.
    func place(_ p: V) -> V {
        let seen = stone.right*p.x+stone.ahead*p.y+stone.up*p.z
        return V(simd_dot(seen,right),simd_dot(seen,ahead),simd_dot(seen,up))
    }
    /// The view that shows what the stone shows: degrees turned counterclockwise, then degrees
    /// the top has come toward the user. A view cannot lean sideways, so that part is left out.
    var view: SIMD2<Double> {
        let x = place(V(1,0,0)), y = place(V(0,1,0)), z = place(V(0,0,1))
        let facing = V(-x.y,-y.y,-z.y) // the stone's side that faces the user
        let top = V(x.z,y.z,z.z) // the stone's side that faces up
        let tip = asin(max(-1,min(1,facing.z)))
        // Which way round comes from the facing side, and from the upper side when the user
        // looks at the top or the bottom.
        let turn = atan2(-facing.x+top.x*facing.z, -facing.y+top.y*facing.z)
        return SIMD2(turn,tip)/radians
    }
    /// How far the stone is turned on the desk, for steering after it lands.
    var heading: Heading {
        let now = right-stone.up*simd_dot(right,stone.up)
        let turned = atan2(simd_dot(simd_cross(stone.right,now),stone.up),simd_dot(stone.right,now))/radians
        return Heading(clockwise:turned,sense:clockwise)
    }
}

/// The side of the model the view shows.
enum Face: String {
    case front = "спереди", back = "сзади", top = "сверху", bottom = "снизу", left = "слева", right = "справа"
    static func seen(_ view: SIMD2<Double>) -> Face {
        if view.y > 45 { return .top }
        if view.y < -45 { return .bottom }
        let turn = view.x - (view.x/360).rounded()*360
        if abs(turn) <= 45 { return .front }
        if abs(turn) >= 135 { return .back }
        return turn > 0 ? .left : .right
    }
}

/// A stone lifted off the desk and turned in the hand. The view shows what the stone shows,
/// so bringing the stone back brings the view back.
struct Air {
    /// SolidCraft orbits about 0.46° for each point of motion.
    static let pointsPerDegree = 2.2
    /// Tipping the stone this far in the hand is a full tilt for the menu.
    static let fullTilt = 30.0
    /// A view that fell behind catches up at about 600° a second.
    private static let stride = 6.0
    enum Event: Equatable {
        case none
        /// Points to orbit by, as a mouse drag: right, then down.
        case drag(SIMD2<Double>)
        /// The menu is open and the button was let go after this many seconds.
        case click(Double)
        /// The button has been down and still long enough.
        case hold
        /// The stone rests on the desk again.
        case down
    }
    /// A click has ended the flight, and the stone is not yet back on the desk.
    private(set) var landing = false
    private(set) var pose: Pose
    private let profile: Alignment
    private let bias: V
    /// The pose's view at the start, with the turn counted on past whole circles.
    private var start: SIMD2<Double>?
    private var turned = 0.0
    /// How far the app's view has been dragged since the start, in degrees.
    private var sent = SIMD2<Double>.zero
    /// The pose the menu opened at.
    private var opened: Pose?
    private var rawPress = false, stable = false, changed = 0.0
    private var pressed: Double?
    private var held = false // this press has already counted as a hold
    private var grip = V.zero
    private var calm: Double?

    init(_ profile: Alignment, pose: Pose, bias: V) {
        self.profile = profile
        self.pose = pose
        self.bias = bias
    }
    mutating func land() {
        if !landing { landing = true; calm = nil }
    }
    var menu: Bool { opened != nil }
    var down: Bool { rawPress || stable }
    var heading: Heading { pose.heading }
    mutating func openMenu() { opened = pose; calm = nil }
    mutating func closeMenu() { opened = nil }
    /// How far the stone has tipped since the menu opened: to the right, then away, in full tilts.
    var tilt: SIMD2<Double> {
        guard let opened else { return .zero }
        var rotation = V.zero
        for axis in [V(1,0,0),V(0,1,0),V(0,0,1)] { rotation += simd_cross(opened.place(axis),pose.place(axis))/2 }
        return SIMD2(rotation.y,-rotation.x)/sin(Self.fullTilt*radians)
    }
    mutating func update(_ s: Sample, period: Double, at time: Double, speed: Double = 1) -> Event {
        let spin = pose.update(s,bias:bias,period:period)
        let now = pose.view
        if start == nil { start = now; turned = now.x }
        turned += (now.x-turned) - ((now.x-turned)/360).rounded()*360

        if s.held != rawPress { rawPress = s.held; changed = time }
        if !stable && !s.held { grip = .zero }
        if rawPress != stable && time-changed >= 0.03 {
            stable = rawPress
            if stable { pressed = changed; held = false }
            else if let since = pressed {
                pressed = nil
                let duration = changed-since
                // A click jolts a stone in the hand, so it forgives some turning; a regrip turns further.
                if !held && magnitude(grip) < 25 {
                    if opened != nil { return .click(duration) }
                    if duration < 0.6 { landing.toggle(); calm = nil; return .none }
                }
            }
        }
        // While the button is down the view holds still, so a press does not shake it.
        if down {
            grip += spin*period
            calm = nil
            if stable, !held, let since = pressed, time-since >= 0.6, magnitude(grip) < 25 {
                held = true
                return .hold
            }
            return .none
        }
        if opened != nil { return .none }
        if landing {
            let strength = magnitude(s.acceleration)
            let resting = (0.9...1.1).contains(strength) && magnitude(s.gyro-bias) < 9
                && angle(s.acceleration/strength,profile.normal) < profile.reach
            guard resting else { calm = nil; return .none }
            let since = calm ?? time
            calm = since
            return time-since >= 0.4 ? .down : .none
        }
        guard let start else { return .none }
        let wanted = SIMD2((turned-start.x)*speed, max(-90,min(90,(now.y-start.y)*speed)))
        var step = wanted-sent
        let length = simd_length(step)
        // At rest only a real difference moves the view, so gravity's small corrections do not shiver it.
        guard length > (spin == .zero ? 0.7 : 0.001) else { return .none }
        if length > Self.stride { step = SIMD2(step.x*Self.stride/length,step.y*Self.stride/length) }
        sent = SIMD2(sent.x+step.x,sent.y+step.y)
        // Counterclockwise from above drags right; the top coming toward you drags down.
        return .drag(SIMD2(step.x*Self.pointsPerDegree,step.y*Self.pointsPerDegree))
    }
}
