import Foundation

func takeTests() throws {
    // A guided recording: every step first shows what comes, then records it.
    let still = Sample(gyro:V(0.5,-1,0),acceleration:V(0,0,1),held:false)
    let tap = Sample(gyro:V(12.25,0,0),acceleration:V(0.125,0,1.5),held:true)
    precondition(Take.steps.map(\.name) == ["rest","single","double","triple","click","knock","place","move","desk","air"])
    precondition(Take.steps.allSatisfy { $0.seconds >= 6 && $0.title.count <= 30 && $0.hint.count <= 76 },"the hint panel holds two short lines")

    var take = Take()
    precondition(take.add(still,at:100) == .ready(0) && take.add(still,at:101) == nil)
    precondition(take.add(still,at:100+Take.lead) == .go(0) && take.add(tap,at:100+Take.lead+0.01) == nil)
    let second = 100+Take.lead+Take.steps[0].seconds
    precondition(take.add(still,at:second-0.01) == nil && take.add(still,at:second) == .ready(1) && !take.done)
    precondition(take.add(still,at:second+Take.lead) == .go(1))

    // One row a reading, with the step and whether it was a time to act.
    let lines = take.csv.split(separator:"\n").map(String.init)
    precondition(lines[0] == "n,t,step,go,held,gx,gy,gz,ax,ay,az")
    precondition(lines.count == 8,"\(lines.count)")
    precondition(lines[1] == "0,0.0000,rest,0,0,0.500,-1.000,0.000,0.0000,0.0000,1.0000",lines[1])
    precondition(lines[4] == "3,3.0100,rest,1,1,12.250,0.000,0.000,0.1250,0.0000,1.5000",lines[4])
    precondition(lines[7].hasPrefix("6,") && lines[7].contains(",single,1,0,"))

    // It ends by itself, once, and takes nothing after.
    var all = Take(), events = [Take.Event]()
    var time = 0.0
    while !all.done && time < 600 {
        if let event = all.add(still,at:time) { events.append(event) }
        time += 0.01
    }
    precondition(events == Take.steps.indices.flatMap { [.ready($0),.go($0)] }+[.done],"\(events)")
    let length = Take.steps.reduce(0) { $0 + Take.lead + $1.seconds }
    precondition(abs(time-length) < 0.05 && length < 180,"\(time) s")
    let rows = all.csv.split(separator:"\n").count
    precondition(all.add(still,at:time+1) == nil && all.csv.split(separator:"\n").count == rows)

    // A break in the stream skips ahead and does not stop it.
    var broken = Take()
    _ = broken.add(still,at:0)
    precondition(broken.add(still,at:Take.lead+Take.steps[0].seconds+Take.lead+1) == .go(1))
}
