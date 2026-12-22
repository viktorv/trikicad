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

struct Alignment: Codable {
    var normal: V
    var right: V
    var forward: V
    var clockwise: Double
    var noise: Double
    var rest: Double
    func valid() -> Bool {
        let a = magnitude(right), b = magnitude(forward)
        return abs(magnitude(normal)-1) < 0.001 && (4...31).contains(a) && (4...31).contains(b)
            && abs(simd_dot(right,forward)) < 0.74*a*b && abs(clockwise) == 1
            && (0.8...4).contains(rest) && (1...15).contains(noise)
    }
    func axes(_ tilt: V, dead: Double) -> SIMD2<Double> {
        let r = simd_dot(right,right), f = simd_dot(forward,forward)
        let cross = simd_dot(right,forward)
        let det = r*f-cross*cross
        let a = simd_dot(tilt,right), b = simd_dot(tilt,forward)
        let vector = SIMD2((a*f-b*cross)/det, (b*r-a*cross)/det)
        let radius = simd_length(vector), length = magnitude(tilt)
        guard radius > 0, length > dead else { return .zero }
        let gain = pow(min(1,(length-dead)/max(0.5,length/radius-dead)),1.65)
        return vector / radius * gain
    }
}

struct Reading {
    var tilt: V = .zero
    var twist = 0.0
    var dt = 0.0
    var held = false
    var click: Double?
}

struct Motion {
    var normal: V?
    private var gravity = V.zero
    private var bias = V.zero
    private var restSamples = [(Double,V,V)]()
    private var last: Double?
    private var filtered = 0.0
    private var rawPress = false
    private var changed = 0.0
    private var stable = false
    private var pressed: Double?
    mutating func update(_ s: Sample, at time: Double) -> Reading? {
        let elapsed = time - (last ?? time)
        if elapsed > 0.3 { self = Motion() }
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
        return Reading(tilt:tilt,twist:filtered,dt:dt,held:stable || rawPress,click:click)
    }
}

struct CalError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Wizard {
    static let steps = ["Покой","Вправо","К экрану","По часовой"]
    static let hints = [
        "Поставь шайбу на стол и отпусти. Запиши одну секунду покоя.",
        "Наклони правый край вниз на 10–17°. Удерживай наклон и нажми запись.",
        "Приподними ближний край. Удерживай наклон к экрану и нажми запись.",
        "Вернись в центр. Нажми запись и плавно поверни шайбу по часовой на 30–45°."
    ]
    var step = 0
    var draft = Alignment(normal:.zero,right:.zero,forward:.zero,clockwise:1,noise:2,rest:1)
    mutating func record(_ readings:[Reading], normal:V) throws {
        guard readings.count >= 15, !readings.contains(where: { $0.held }) else {
            throw CalError("Проверь связь и отпусти кнопку Triki. Повтори запись.")
        }
        let avg = readings.reduce(V.zero) { $0 + $1.tilt } / Double(readings.count)
        switch step {
        case 0:
            let peak = readings.map { magnitude($0.tilt) }.max()!
            let drift = readings.map { abs($0.twist) }.max()!
            guard peak < 3, drift < 9 else { throw CalError("Шайба двигалась. Сбрось ноль и повтори.") }
            draft.normal = normal
            draft.rest = max(1.0,peak+0.6)
            draft.noise = max(2,drift+1.5)
        case 1,2:
            guard (4...30).contains(magnitude(avg)), readings.allSatisfy({ magnitude($0.tilt-avg) < 2.4 }) else {
                throw CalError("Удерживай наклон 4–30° неподвижно всю секунду.")
            }
            if step == 1 { draft.right = avg }
            else {
                draft.forward = avg
                guard draft.valid() else { throw CalError("Оси слишком близки. Наклони строго к экрану.") }
            }
        case 3:
            let net = readings.reduce(0.0) { $0+$1.twist*$1.dt }
            let total = readings.reduce(0.0) { $0+abs($1.twist)*$1.dt }
            guard abs(net) > 9, abs(net) > 0.8*total else { throw CalError("Поверни по часовой во время записи, без возврата.") }
            draft.clockwise = net > 0 ? 1 : -1
        default: throw CalError("Начни калибровку заново.")
        }
        step += 1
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
