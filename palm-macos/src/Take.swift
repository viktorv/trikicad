import Foundation

/// A guided recording of the raw sensor, to see whether taps on the stone can be told apart from
/// clicks, knocks on the desk and putting it down.
struct Take {
    struct Step { let name:String, title:String, hint:String, seconds:Double }
    /// Time to read what comes next, recorded too but marked as not yet acting.
    static let lead = 3.0
    static let steps = [
        Step(name:"rest",title:"Hands off",hint:"Leave the stone alone on the desk",seconds:6),
        Step(name:"single",title:"Single taps",hint:"Tap beside the button with one finger, about once a second",seconds:10),
        Step(name:"double",title:"Double taps",hint:"Tap twice, wait a moment, tap twice again",seconds:14),
        Step(name:"triple",title:"Triple taps",hint:"Three quick taps, wait a moment, again",seconds:14),
        Step(name:"click",title:"Click the button",hint:"Press it as you usually do, a few times",seconds:10),
        Step(name:"knock",title:"Knock on the desk",hint:"Knock next to the stone without touching it",seconds:10),
        Step(name:"place",title:"Lift and put down",hint:"Pick the stone up and put it back, a few times",seconds:14),
        Step(name:"move",title:"Tilt and turn",hint:"Rock and turn it as you do when working",seconds:14),
        Step(name:"desk",title:"Type and use the trackpad",hint:"Leave the stone alone",seconds:10),
        Step(name:"air",title:"Taps in the hand",hint:"Hold the stone up and tap it twice, a few times",seconds:14)
    ]
    /// What starts with a reading, for the screen.
    enum Event:Equatable { case ready(Int), go(Int), done }
    private var began:Double?
    private var step = -1, going = false
    private(set) var done = false
    private var rows = ["n,t,step,go,held,gx,gy,gz,ax,ay,az"]
    var csv:String { rows.joined(separator:"\n")+"\n" }
    /// One reading as it came from the sensor, before any filter.
    mutating func add(_ s:Sample,at time:Double)->Event? {
        guard !done else { return nil }
        let start = began ?? time
        began = start
        var left = time-start, i = 0
        while i < Self.steps.count && left >= Self.lead+Self.steps[i].seconds-1e-9 { left -= Self.lead+Self.steps[i].seconds; i += 1 }
        if i == Self.steps.count { done = true; return .done }
        let go = left >= Self.lead-1e-9
        let gyro = [s.gyro.x,s.gyro.y,s.gyro.z].map { String(format:"%.3f",$0) }
        let acceleration = [s.acceleration.x,s.acceleration.y,s.acceleration.z].map { String(format:"%.4f",$0) }
        let fields = [String(rows.count-1),String(format:"%.4f",time-start),Self.steps[i].name,go ? "1" : "0",s.held ? "1" : "0"]+gyro+acceleration
        rows.append(fields.joined(separator:","))
        if i != step { step = i; going = go; return go ? .go(i) : .ready(i) }
        if go && !going { going = true; return .go(i) }
        return nil
    }
}
