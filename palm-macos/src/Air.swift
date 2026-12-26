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
    /// The same as a view that can also lean: degrees turned counterclockwise, then the top toward
    /// the user, then rolled clockwise about the line of sight, applied in that order.
    var angles: V {
        let x = place(V(1,0,0)), y = place(V(0,1,0)), z = place(V(0,0,1))
        let facing = V(-x.y,-y.y,-z.y), top = V(x.z,y.z,z.z)
        let tip = asin(max(-1,min(1,facing.z)))
        // The side facing the user gives the turn, except looking straight down or up, where the
        // upper side has to.
        let turn = hypot(facing.x,facing.y) > 1e-6 ? atan2(-facing.x,-facing.y) : atan2(top.x*facing.z,top.y*facing.z)
        // What the turn and the tilt leave over is the roll.
        let yaw = simd_quatd(angle:turn,axis:V(0,0,1)), pitch = simd_quatd(angle:tip,axis:V(1,0,0))
        var along = 0.0, across = 0.0
        for (axis,now) in [(V(1,0,0),x),(V(0,1,0),y),(V(0,0,1),z)] {
            let flat = pitch.act(yaw.act(axis))
            along += now.x*flat.x+now.z*flat.z
            across += now.x*flat.z-now.z*flat.x
        }
        return V(turn,tip,atan2(across,along))/radians
    }
    /// The view for a window that cannot lean sideways but goes over the top: degrees turned
    /// counterclockwise, then the top toward the user, all the way round. `over` says it was upside
    /// down a moment ago. A stone rolled onto its other face is shown by going over, which it does
    /// only past its side, so that it does not flicker there.
    func turntable(over: Bool) -> (view: SIMD2<Double>, over: Bool) {
        let x = place(V(1,0,0)), y = place(V(0,1,0)), z = place(V(0,0,1))
        let right = V(x.x,y.x,z.x), facing = V(-x.y,-y.y,-z.y), top = V(x.z,y.z,z.z)
        // The nearest such view with the model upright or upside down, and how near it is.
        func fit(_ side: Double) -> (view: SIMD2<Double>, near: Double) {
            let turn = atan2(-side*facing.x+top.x*facing.z, -side*facing.y+top.y*facing.z)
            let along = top.z-facing.x*sin(turn)-facing.y*cos(turn)
            let across = facing.z+top.x*sin(turn)+top.y*cos(turn)
            let near = right.x*cos(turn)-right.y*sin(turn)+hypot(along,across)
            return (SIMD2(turn,atan2(across,along))/radians, near)
        }
        let held = fit(over ? -1 : 1), other = fit(over ? 1 : -1)
        return other.near > held.near+0.7 ? (other.view, !over) : (held.view, over)
    }
    /// Where the nose points, if the stone rests within so many degrees of level.
    func resting(within degrees: Double) -> Heading? { angle(up,stone.up) < degrees ? heading : nil }
    /// How far the stone is turned on the desk, for steering after it lands.
    var heading: Heading {
        let now = right-stone.up*simd_dot(right,stone.up)
        let turned = atan2(simd_dot(simd_cross(stone.right,now),stone.up),simd_dot(stone.right,now))/radians
        return Heading(clockwise:turned,sense:clockwise)
    }
}

/// The side of the model the view shows.
enum Face: String {
    case front, back, top, bottom, left, right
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
    /// SolidCraft orbits 0.008 radians for each point of motion.
    static let pointsPerDegree = 1/(0.008/radians)
    /// SolidCraft takes 250 points a second on each axis and drops what piles up beyond a second.
    static let pointsPerSecond = 240.0
    /// SolidCraft animates to a named view for up to a second, and any change of view meanwhile stops it halfway.
    static let viewSettles = 1.2
    /// Tipping the stone this far in the hand is a full tilt for the menu.
    static let fullTilt = 30.0
    enum Event: Equatable {
        case none
        /// Points to drag the view by: right, down.
        case turn(SIMD2<Double>)
        /// The view to set: radians turned counterclockwise, then the top toward the user, then
        /// rolled clockwise. The model then lies as the stone does.
        case look(V)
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
    /// The app's view can be set outright. Otherwise it is dragged on from where it was, without roll.
    private let direct: Bool
    /// The dragged view goes over the top, as a 3D Builds model does.
    private let flips: Bool
    private var over = false
    /// Which way sideways a flipping view goes is settled when a drag begins.
    private var mirrored = false, moved = -1.0
    private var quietUntil = 0.0
    private var slowSince: Double?
    /// The pose's view at the start, with turn and tip counted on past whole circles.
    private var start: SIMD2<Double>?
    private var turned = 0.0, tipped = 0.0
    /// What the app's view has been turned by since the start, in degrees.
    private var sent = V.zero
    /// The pose the view was last set to.
    private var looked: Pose?
    /// The pose the menu opened at.
    private var opened: Pose?
    private var rawPress = false, stable = false, changed = 0.0
    private var pressed: Double?
    private var held = false // this press has already counted as a hold
    private var grip = V.zero
    private var calm: Double?

    /// Scales points asked for over `dt` seconds down to what SolidCraft takes, keeping their direction.
    static func within(_ points: SIMD2<Double>, dt: Double) -> SIMD2<Double> {
        let most = max(abs(points.x),abs(points.y)), room = pointsPerSecond*dt
        return most > room ? SIMD2(points.x*room/most,points.y*room/most) : points
    }
    /// A flipping view is taken to have started as its home view is, the top this far toward the user.
    static let homeTip = 30.0
    init(_ profile: Alignment, pose: Pose, bias: V, direct: Bool = false, flips: Bool = false) {
        self.direct = direct
        self.flips = flips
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
    /// Holds the view back while the app is busy with a view command of its own, and sets it
    /// again afterwards, as that command may have left it elsewhere.
    mutating func wait(until time: Double) { quietUntil = time; looked = nil }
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
        let now: SIMD2<Double>
        if flips { (now,over) = pose.turntable(over:over) } else { now = pose.view }
        if start == nil { start = now; turned = now.x; tipped = now.y }
        turned += (now.x-turned) - ((now.x-turned)/360).rounded()*360
        tipped += (now.y-tipped) - ((now.y-tipped)/360).rounded()*360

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
        guard let start, time >= quietUntil else { return .none }
        // At rest only a real difference moves the view, so gravity's small corrections do not shiver it.
        let least = spin == .zero ? 0.7 : 0.001
        if !direct {
            let tip = flips ? (tipped-start.y)*speed : max(-90,min(90,(now.y-start.y)*speed))
            let wanted = SIMD2((turned-start.x)*speed, tip)
            var step = wanted-SIMD2(sent.x,sent.y)
            let length = simd_length(step)
            guard length > least else { return .none }
            // A mouse drag has no limit of speed, only no sudden leaps.
            if length > 6 { step = SIMD2(step.x*6/length,step.y*6/length) }
            // A flipping view mirrors sideways while upside down, from when the drag begins.
            if flips {
                if time-moved > 0.25 { mirrored = cos((Self.homeTip+sent.y)*radians) < -0.25 }
                moved = time
            }
            sent += V(step.x,step.y,0)
            // Counterclockwise from above drags right; the top coming toward you drags down.
            return .turn(SIMD2(mirrored ? -step.x : step.x,step.y)*Self.pointsPerDegree)
        }
        if let looked, [V(1,0,0),V(0,1,0),V(0,0,1)].allSatisfy({ angle(looked.place($0),pose.place($0)) <= least }) { return .none }
        looked = pose
        return .look(pose.angles*radians)
    }
}
