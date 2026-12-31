import Foundation
import simd
@main struct Tests {
    static func main() throws {
        var decoder = Decoder()
        let frame:[UInt8] = [34,1,242,255,0,0,0,0,0,8,0,0,0,0]
        precondition(decoder.feed(Data([0,2,34])).isEmpty)
        let pair = decoder.feed(Data(Array(frame.dropFirst()) + frame))
        precondition(pair.count == 2 && pair[0].held && pair[0].acceleration.x == 1 && pair[1].gyro.x < -0.97)
        for n in [V(1,0,0),V(0,0,1),simd_normalize(V(0,0.26,-0.97)),V(-1,0,0)] {
            let right = simd_normalize(simd_cross(n,V(0,1,0)))
            let f = simd_cross(n,right)
            var motion = Motion(), wizard = Wizard(), t = 0.0
            func simulate(_ direction:V, _ speed:Double = 0,_ held:Bool = false,_ count:Int = 80) -> [Reading] {
                var out = [Reading]()
                for _ in 0..<count {
                    t += 0.02
                    let g = direction == .zero ? n : n*cos(12*radians)+direction*sin(12*radians)
                    let sample = Sample(gyro:V(1,0,-0.5)+n*speed,acceleration:g,held:held)
                    if let r = motion.update(sample,at:t) { out.append(r) }
                }
                return out
            }
            _ = simulate(.zero)
            guard let actual = motion.normal, angle(actual,n) < 0.0001 else { fatalError() }
            try wizard.record(simulate(.zero),normal:n)
            try wizard.record(Array(simulate(right).suffix(50)),normal:n)
            do { try wizard.record(Array(simulate(right).suffix(50)),normal:n); fatalError() } catch is CalError {}
            try wizard.record(Array(simulate(f).suffix(50)),normal:n)
            _ = simulate(.zero)
            try wizard.record(simulate(.zero,-25),normal:n)
            let saved = try JSONEncoder().encode(wizard.draft)
            let a = try JSONDecoder().decode(Alignment.self,from:saved)
            precondition(a.valid() && a.clockwise == -1 && wizard.step == 4)
            let x = a.axes(simulate(right).last!.tilt,dead:a.rest)
            let y = a.axes(simulate(-f).last!.tilt,dead:a.rest)
            precondition(x.x > 0.99 && abs(x.y)<0.001 && y.y < -0.99 && abs(y.x)<0.001)
            let press = simulate(.zero,0,true,12)+simulate(.zero)
            let clicks = press.compactMap{$0.click}
            precondition(clicks.count == 1 && abs(clicks[0]-0.24)<0.001)
            t += 1
            precondition(simulate(.zero,0,false,5).isEmpty && motion.normal == nil)
        }
        var prefs = Preferences()
        for c in Context.allCases {
            var m = prefs.map(c)
            precondition(m.valid(c))
            var t = m.tools[0]
            for _ in m.tools { t = m.next(t) }
            precondition(t == m.tools[0] && m.cycle(0.1) != m.cycle(0.6))
            m.tools.reverse(); m.speed = 1.4
            prefs.maps[c] = m
        }
        let own = "pl.servil.palm"
        precondition(prefs.context("com.apple.finder",own:own) == nil)
        prefs.desktop = true; prefs.haptics = true
        let config = try JSONDecoder().decode(Preferences.self,from:JSONEncoder().encode(prefs))
        precondition(config.haptics && config.map(.cad).tools.first == .zoom && config.map(.chat).speed == 1.4)
        precondition(config.context("com.apple.finder",own:own) == .desktop && config.context(own,own:own) == nil)
        precondition(config.context("com.adobe.PremierePro.25",own:own) == .premiere)
        precondition(config.context("com.lemon.lvoverseas",own:own) == .capcut)
        precondition(Context.allCases.filter{$0.actions.contains(.cut)} == [.premiere])
        precondition(Grip.left.side != Grip.right.side && Feedback.mode.pulses != Feedback.action.pulses)
        var pointer = Pointer()
        let moved = (0..<100).reduce(SIMD2<Double>.zero) {v,_ in v+pointer.move(SIMD2(0.01,0.02),dt:0.02,gain:1)}
        precondition(moved == SIMD2(25,-50))
        precondition(pointer.move(.zero,dt:0.02,gain:1) == .zero && pointer.remainder == .zero)
        let blender = "org.blenderfoundation.blender"
        precondition(Mode.forApp(blender) == .blender && prefs.context(blender,own:own) == .blender)
        precondition(Context.allCases.filter(\.bridged) == [.cad,.blender] && Context.allCases.filter(\.spatial) == [.cad,.sculpt,.blender,.builds])
        precondition(Preferences().map(.blender).tools == [.orbit,.pan,.zoom] && Preferences().map(.blender).action == .fit)
        print("PASS 9 profiles, click mapping, desktop lock, app routing, haptic cues, cursor integration and stop")
        var jog = Jog()
        let frames = (0..<50).map { _ in jog.frames(rate:40,dt:0.02,sensitivity:1) }.reduce(0,+)
        precondition(frames == 10)
        precondition(Mode.forApp("com.lemon.lvoverseas") == .edit && Mode.forApp("com.openai.codex") == .chat && Mode.forApp("com.apple.Finder") == .monitor)
        // The hint stays a small pill: its second line shows only where there is something to do or read.
        precondition(Hint.detail("Chat apps · Tilt sets the cursor speed",icon:"cursorarrow") == nil && Hint.detail("Let go to send",icon:"mic") == nil)
        precondition(["exclamationmark.triangle","scope","hourglass","record.circle","checkmark.circle"].allSatisfy { Hint.detail("Why",icon:$0) == "Why" })
        // While PALM looks for Triki it looks for as long as it takes; a Triki it holds is dropped when silent.
        precondition(Watchdog.lapse(held:false,taken:0,last:0,now:9999) == nil)
        precondition(Watchdog.lapse(held:true,taken:100,last:0,now:117) == nil && Watchdog.lapse(held:true,taken:100,last:0,now:119) != nil)
        precondition(Watchdog.lapse(held:true,taken:100,last:200,now:204) == nil && Watchdog.lapse(held:true,taken:100,last:200,now:206) != nil)
        // A stone left alone is let go to sleep, and taken back once it has been silent and speaks again.
        let idle = Sample(gyro:V(1,0,0),acceleration:V(0,0,1),held:false)
        func lies(_ nap:inout Nap,from:Double,to:Double)->Double? { stride(from:from,through:to,by:1).first { nap.untouched(idle,at:$0) } }
        var alone = Nap()
        precondition(lies(&alone,from:0,to:2*Nap.after) == Nap.after)
        for touch in [Sample(gyro:V(20,0,0),acceleration:V(0,0,1),held:false),Sample(gyro:V(0,0,0),acceleration:V(0,0,1),held:true)] {
            var used = Nap()
            precondition(lies(&used,from:0,to:500) == nil && !used.untouched(touch,at:501))
            precondition(lies(&used,from:502,to:2*Nap.after) == 501+Nap.after,"moving or pressing starts the wait again")
        }
        var back = Nap()
        precondition(lies(&back,from:0,to:300) == nil && lies(&back,from:400,to:400+2*Nap.after) == 400+Nap.after,"a break in the stream starts it again")
        var nap = Nap()
        precondition(nap.advertised(at:0) && !nap.asleep,"awake, any Triki is taken")
        nap.sleep(at:1000)
        precondition(nap.asleep && (1001...1180).allSatisfy { !nap.advertised(at:Double($0)) },"it still calls after being let go")
        precondition(nap.advertised(at:1181+Nap.silence) && !nap.asleep,"woken")
        nap.sleep(at:2000)
        precondition(nap.advertised(at:2060),"silent since it was let go")
        nap.sleep(at:3000); nap.wake()
        precondition(!nap.asleep && nap.advertised(at:3001),"Connect takes it at once")
        precondition(Hint.detail("Why",icon:"moon.zzz") == "Why")
        // Triki's battery is shown only when it answers with a level.
        precondition(Battery.level(Data([87])) == 87 && Battery.level(Data([100])) == 100 && Battery.level(Data([1])) == 1)
        precondition([Data(),Data([0]),Data([101]),Data([255]),Data([50,0])].allSatisfy { Battery.level($0) == nil },"not a level")
        precondition([100,88,87,63,62,38,37,13,12,1].map(Battery.symbol) == ["100","100","75","75","50","50","25","25","0","0"].map { "battery."+$0+"percent" })
        print("PASS packets, 4 orientations, rest, axis rejection, directions, twist, persistence, button, timeout, jog and profiles")
        try stoneTests()
        try flightTests()
        try menuTests()
        try buildsTests()
        try talkTests()
        try takeTests()
        try tapTests()
        try pictureTests()
        try channelTests()
        if CommandLine.arguments.contains("--bridge") {
            let bridge = Bridge()
            bridge.start()
            RunLoop.main.run(until:Date().addingTimeInterval(4))
            print(bridge.status)
        }
    }
}
