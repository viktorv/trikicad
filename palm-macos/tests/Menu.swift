import Foundation
import simd

func menuTests() throws {
    // What the menu holds: the profile's tools, plus its action where no other gesture reaches it.
    var cad = Context.cad.defaults
    cad.tools = [.zoom,.orbit,.pan,.pointer]
    precondition(Choice.list(cad,lifts:false) == [.tool(.zoom),.tool(.orbit),.tool(.pan),.tool(.pointer)])
    precondition(Choice.list(cad,lifts:true) == [.tool(.zoom),.tool(.orbit),.tool(.pan),.tool(.pointer),.action(.fit)])
    cad.action = .none
    precondition(Choice.list(cad,lifts:true).count == 4)

    // Tilting toward an item picks it, clockwise from the top. Level keeps the pick.
    var ring = Ring(count:4,current:2)
    precondition(ring.pick == 2,"opens on the tool in use")
    ring.tilt(.zero)
    precondition(ring.pick == 2)
    for (axes,item) in [(SIMD2(0.0,0.8),0),(SIMD2(0.8,0.0),1),(SIMD2(0.0,-0.8),2),(SIMD2(-0.8,0.0),3),(SIMD2(-0.2,0.8),0)] {
        ring.tilt(axes)
        precondition(ring.pick == item,"tilt \(axes) picked \(ring.pick)")
        ring.tilt(.zero)
        precondition(ring.pick == item,"level lost the pick")
    }
    ring.tilt(SIMD2(0.05,-0.05))
    precondition(ring.pick == 0,"a tremor moved the pick")
    var five = Ring(count:5,current:0)
    five.tilt(SIMD2(0.95,0.31)) // 72 degrees clockwise from the top
    precondition(five.pick == 1)

    // A press held still opens the menu once; turning a stone while holding does not.
    var hold = Hold()
    func run(_ h:inout Hold,held:Bool,turned:Double = 0,from:Double,to:Double) -> Int {
        stride(from:from,to:to,by:0.01).filter { h.reached(0.6,held:held,turned:turned,at:$0) }.count
    }
    precondition(run(&hold,held:true,from:0,to:0.55) == 0)
    precondition(run(&hold,held:true,from:0.55,to:2) == 1,"menu did not open once at 0.6 s")
    precondition(run(&hold,held:false,from:2,to:2.1) == 0)
    precondition(run(&hold,held:true,turned:20,from:3,to:4) == 0,"opened while the stone was being set straight")

    // Preferences saved before the sound switch existed still load.
    let old = try JSONEncoder().encode(Preferences())
    precondition(!String(data:old,encoding:.utf8)!.contains("sound"))
    let loaded = try JSONDecoder().decode(Preferences.self,from:old)
    precondition(loaded.sound == nil && loaded.push == nil && loaded.pushFull == 4)
    print("PASS menu: items, tilt to pick, hold to open, saved preferences")
}
