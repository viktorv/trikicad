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

    // A pointer over the menu names the item there; the middle and outside name none.
    for (offset,item) in [(SIMD2(0.0,104),0),(SIMD2(104.0,0),1),(SIMD2(0.0,-104),2),(SIMD2(-104.0,0),3),(SIMD2(-30.0,110),0)] {
        precondition(Ring.item(at:offset,count:4) == item,"\(offset) is \(String(describing:Ring.item(at:offset,count:4)))")
    }
    precondition(Ring.item(at:SIMD2(99,32),count:5) == 1) // 72 degrees clockwise from the top
    precondition(Ring.item(at:SIMD2(10,-12),count:4) == nil && Ring.item(at:SIMD2(0,175),count:4) == nil && Ring.item(at:SIMD2(0,104),count:0) == nil)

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
    // The app speaks English, and what it saved when it spoke Russian still loads.
    func english(_ text: String) -> Bool { !text.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) } }
    var words = Tool.allCases.map(\.title)+Tool.allCases.map(\.hint)+Action.allCases.map(\.title)+Context.allCases.map(\.title)
    words += Grip.allCases.flatMap { [$0.title,$0.side] } + Context.allCases.map { $0.defaults.summary }
    words += [Feedback.mode.rawValue,Feedback.action.rawValue] + Mode.allCases.map(\.rawValue) + Mode.allCases.map(\.explanation)
    for stone in [false,true] {
        var wizard = Wizard(stone:stone)
        words += wizard.steps
        for step in 0..<wizard.steps.count { wizard.step = step; words.append(wizard.hint) }
    }
    words += [Face.front,.back,.top,.bottom,.left,.right].map(\.rawValue)
    for text in words { precondition(english(text),"not English: \(text)") }
    let saved = #"{"maps":["SolidCraft",{"tools":["Орбита","Зум"],"action":"Левый клик","tapCycles":true,"speed":1.5}],"desktop":false,"hud":true,"haptics":false,"dwell":1.3,"dead":1.5}"#
    let kept = try JSONDecoder().decode(Preferences.self,from:Data(saved.utf8))
    precondition(kept.map(.cad).tools == [.orbit,.zoom] && kept.map(.cad).action == .click && kept.map(.cad).speed == 1.5,"saved profile lost: \(kept.map(.cad))")
    precondition(Grip.left.rawValue == "Левая","the name the calibration is saved under changed")
    print("PASS menu: items, tilt to pick, hold to open, saved preferences")
}
