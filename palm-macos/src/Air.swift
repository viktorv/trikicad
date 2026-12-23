import Foundation
import simd

/// A stone lifted off the desk and turned in the hand. The view follows it one to one
/// about the desk's own axes, however the stone is held.
struct Air {
    /// SolidCraft orbits about 0.46° for each point of motion.
    static let pointsPerDegree = 2.2
    enum Event {
        case none
        /// Points to orbit by, as a mouse drag: right, then down.
        case drag(SIMD2<Double>)
        /// The button was held still for this many seconds.
        case hold(Double)
        /// The stone rests on the desk again.
        case down
    }
    /// A click has ended the flight, and the stone is not yet back on the desk.
    private(set) var landing = false
    private let profile: Alignment
    private let bias: V
    /// The desk's up and right, as the sensor sees them now.
    private var up: V
    private var right: V
    private var started = false
    private var rawPress = false, stable = false, changed = 0.0
    private var pressed: Double?
    private var grip = V.zero
    private var calm: Double?

    init(_ profile: Alignment, heading: Heading, bias: V) {
        self.profile = profile
        self.bias = bias
        up = profile.normal
        let turn = simd_quatd(angle:heading.turned*profile.clockwise*radians,axis:profile.normal)
        right = turn.act(Self.right(of:profile))
    }
    /// The desk's right at zero heading. Pushing the right side down tips "up" to the left.
    private static func right(of profile: Alignment) -> V {
        -simd_normalize(profile.right-profile.normal*simd_dot(profile.right,profile.normal))
    }
    /// How far the stone is turned on the desk, for steering after it lands.
    var heading: Heading {
        let zero = Self.right(of:profile), n = profile.normal
        let now = right-n*simd_dot(right,n)
        let clockwise = atan2(simd_dot(simd_cross(zero,now),n),simd_dot(zero,now))/radians
        return Heading(clockwise:clockwise,sense:profile.clockwise)
    }
    mutating func land() {
        if !landing { landing = true; calm = nil }
    }
    mutating func update(_ s: Sample, period: Double, at time: Double) -> Event {
        let strength = magnitude(s.acceleration)
        let gravity = s.acceleration/strength
        let weighed = (0.9...1.1).contains(strength) // only then is the reading mostly gravity
        if !started && weighed { up = gravity; started = true }
        // A sensor that calibrates the other way round reads its rotation mirrored.
        let spin = (s.gyro-bias) * -profile.clockwise
        let rate = magnitude(spin)
        let moving = rate > profile.noise
        if moving {
            let turn = simd_quatd(angle:-rate*period*radians,axis:spin/rate)
            up = turn.act(up); right = turn.act(right)
        }
        if weighed { up = simd_normalize(up+(gravity-up)*(1-exp(-period/0.5))) }
        right = simd_normalize(right-up*simd_dot(right,up))

        if s.held != rawPress { rawPress = s.held; changed = time }
        if !stable && !s.held { grip = .zero }
        if rawPress != stable && time-changed >= 0.03 {
            stable = rawPress
            if stable { pressed = changed }
            else if let since = pressed {
                pressed = nil
                let duration = changed-since
                // A click jolts a stone in the hand, so a short press forgives more turning than a hold.
                guard magnitude(grip) < (duration < 0.6 ? 25 : 8) else { return .none }
                guard duration < 0.6 else { return .hold(duration) }
                landing.toggle(); calm = nil
                return .none
            }
        }
        // Holding the button freezes the view, so the hand can take a new grip.
        if s.held || stable {
            if moving { grip += spin*period }
            calm = nil
            return .none
        }
        if landing {
            let resting = weighed && magnitude(s.gyro-bias) < 9 && angle(gravity,profile.normal) < profile.reach
            guard resting else { calm = nil; return .none }
            let since = calm ?? time
            calm = since
            return time-since >= 0.4 ? .down : .none
        }
        guard moving else { return .none }
        // Counterclockwise from above drags right; the top coming toward you drags down.
        let points = period*Self.pointsPerDegree
        return .drag(SIMD2(simd_dot(spin,up)*points,simd_dot(spin,right)*points))
    }
}
