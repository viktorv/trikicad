import Foundation
import simd
#if canImport(AppKit)
import AppKit
#endif

/// Reads scrolls the way the model window of 3D Builds does. The browser turns a scroll of x right
/// and y down into negative deltas. There a plain scroll moves the model across the view and one
/// with Shift orbits it, 0.0055 radians for each 0.9 of a point, sideways mirrored while upside down.
private struct Viewer {
    var turned = 0.0, tipped: Double // degrees: the front toward the right, the top toward the user
    var moved = SIMD2<Double>.zero // points the model was panned: right, down
    var size = 1.0
    var travel = SIMD2<Double>.zero // all the turning there was, whichever way
    private var last = -1.0, mirrored = false
    init(tipped: Double = 0) { self.tipped = tipped }
    mutating func take(_ e: ViewScroll.Event?, at time: Double = 0) {
        guard let e else { return }
        // Which way sideways goes is settled when a scroll begins.
        if time-last > 0.25 { mirrored = cos(tipped*radians) < -0.25 }
        last = time
        let deltaX = -Double(e.x), deltaY = -Double(e.y)
        if e.flags & ViewScroll.command != 0 {
            size /= exp(max(-0.35,min(0.35,deltaY*0.01))) // the view's factor is a distance
            return
        }
        // With no sideways part the view takes a scroll for a mouse wheel's, and zooms.
        precondition(deltaX != 0 && deltaY != 0, "\(e) could pass for a mouse wheel")
        // Two taken together, as browsers do once a frame, must stay under a wheel's notch of 40.
        precondition(abs(deltaX) < 20 && abs(deltaY) < 20, "\(e) could pass for a notch")
        guard e.flags & ViewScroll.shift != 0 else { moved -= SIMD2(deltaX,deltaY); return }
        let step = SIMD2(-deltaX,-deltaY)*0.9*0.0055/radians
        turned += mirrored ? -step.x : step.x
        tipped += step.y
        travel += SIMD2(abs(step.x),abs(step.y))
    }
}

/// How far apart two angles are, whole turns aside.
private func apart(_ a: Double,_ b: Double) -> Double { abs(a-b-((a-b)/360).rounded()*360) }

func buildsTests() throws {
    let claude = "com.anthropic.claudefordesktop", chrome = "com.google.Chrome", own = "pl.servil.palm"

    // A 3D Builds view is a profile like Blender's: a model to turn and a stone to lift.
    let c = Context.builds, d = c.defaults
    precondition(c.title == "3D Builds" && c.spatial && !c.bridged)
    precondition(c.tools == [.orbit,.pan,.zoom,.pointer] && d.tools == [.orbit,.pan,.zoom])
    precondition(d.action == .dictate && d.tapCycles && d.valid(c))
    precondition(d.press(0.3,lifts:true) == .lift && d.press(0.7,lifts:true) == .menu)

    // Claude and the browsers can show one. It is gone into and out of by hand.
    for app in [claude,chrome,"com.apple.Safari","company.thebrowser.Browser","org.mozilla.firefox"] {
        precondition(Context.shows3D(app),app)
    }
    for app in ["com.openai.codex","com.apple.finder","org.blenderfoundation.blender","com.apple.Terminal"] {
        precondition(!Context.shows3D(app),app)
    }
    var prefs = Preferences()
    precondition(prefs.context(claude,own:own) == .chat && prefs.context(claude,own:own,view3D:true) == .builds)
    precondition(prefs.context("com.openai.codex",own:own,view3D:true) == .chat)
    precondition(prefs.context(chrome,own:own,view3D:true) == nil,"a browser is controlled only with Desktop on")
    prefs.desktop = true
    precondition(prefs.context(chrome,own:own) == .desktop && prefs.context(chrome,own:own,view3D:true) == .builds)
    precondition(prefs.context("io.tangencylabs.solidcraft",own:own,view3D:true) == .cad)
    precondition(prefs.context(own,own:own,view3D:true) == nil)

    // The menu is the way in and out.
    precondition(Choice.view(in:.chat,app:claude) == .enter3D && Choice.view(in:.desktop,app:chrome) == .enter3D)
    precondition(Choice.view(in:.chat,app:"com.openai.codex") == nil && Choice.view(in:.desktop,app:"com.apple.finder") == nil)
    precondition(Choice.view(in:.builds,app:claude) == .leave3D && Choice.view(in:.cad,app:claude) == nil)
    precondition(Choice.list(Context.chat.defaults,lifts:false,view:.enter3D) == [.tool(.scroll),.tool(.pointer),.enter3D])
    precondition(Choice.list(d,lifts:true,view:.leave3D) == [.tool(.orbit),.tool(.pan),.tool(.zoom),.action(.dictate),.leave3D])
    for item in [Choice.enter3D,.leave3D] { precondition(!item.title.isEmpty && !item.icon.isEmpty) }
    precondition(Choice.enter3D.title == "3D Builds" && Choice.enter3D.title != Choice.leave3D.title)

    // With Shift two fingers orbit. Points are those a drag is counted in elsewhere: 0.008 radians each.
    var scroll = ViewScroll(), view = Viewer()
    let quarter = 90*Air.pointsPerDegree
    for _ in 0..<60 { view.take(scroll.orbit(SIMD2(quarter/60,0))) }
    precondition(abs(view.turned-90) < 1 && abs(view.tipped) < 0.6,"a quarter turn gave \(view.turned), \(view.tipped)")
    for _ in 0..<60 { view.take(scroll.orbit(SIMD2(-quarter/60,quarter/120))) }
    precondition(abs(view.turned) < 1 && abs(view.tipped-45) < 1,"back and half down gave \(view.turned), \(view.tipped)")
    precondition(scroll.orbit(.zero) == nil,"a still stone scrolls")
    // Slow motion adds up rather than being rounded away.
    scroll = ViewScroll(); view = Viewer()
    for _ in 0..<500 { view.take(scroll.orbit(SIMD2(0.1,-0.1))) }
    let slow = 50*0.008/radians
    precondition(abs(view.turned-slow) < 1 && abs(view.tipped+slow) < 1,"slow gave \(view.turned), \(view.tipped)")
    // A sudden leap is cut short, and does not go on turning afterwards.
    scroll = ViewScroll()
    precondition(scroll.orbit(SIMD2(5000,0))?.x == 19)
    precondition(scroll.orbit(SIMD2(0.001,0))?.x == 19 && scroll.orbit(SIMD2(0.001,0)) == nil)

    // Without it they pan, point for point.
    scroll = ViewScroll(); view = Viewer()
    for _ in 0..<50 { view.take(scroll.pan(SIMD2(4,-2))) }
    precondition(abs(view.moved.x-200) <= 1 && abs(view.moved.y+100) <= 1,"panned \(view.moved)")
    precondition(view.turned == 0 && view.tipped == 0)
    // With ⌘ they zoom: more than nothing comes closer, as for Blender and SolidCraft.
    scroll = ViewScroll(); view = Viewer()
    for _ in 0..<100 { view.take(scroll.zoom(0.2)) }
    precondition(view.size > 1.5 && view.size < 3,"zoomed in \(view.size)")
    for _ in 0..<100 { view.take(scroll.zoom(-0.2)) }
    precondition(abs(view.size-1) < 0.05,"zoomed back \(view.size)")
    precondition(scroll.zoom(0) == nil && scroll.zoom(1)?.x == 0)
    // Each says its own keys, so one held for voice input does not change what it means.
    precondition(scroll.orbit(SIMD2(5,5))?.flags == ViewScroll.shift && scroll.pan(SIMD2(5,5))?.flags == 0)

    // A stone in the hand turns the model with it, over the top and round, and put back it
    // brings the view back. The view starts tipped as the window's home view is.
    for (up,gyro) in [(1.0,1.0),(-1.0,-1.0),(1.0,-1.0),(-1.0,1.0)] {
        let profile = sensorProfile(up:up,turn:gyro)
        func lifted() -> (Held,Air,Viewer,ViewScroll) {
            var stone = Held(); stone.gravitySign = up; stone.turnSign = gyro
            var air = Air(profile,pose:Pose(profile,heading:Heading()),bias:stone.bias,flips:true)
            stone.run(&air,seconds:0.3); stone.events.removeAll()
            return (stone,air,Viewer(tipped:30),ViewScroll())
        }
        var (stone,air,view,scroll) = lifted()
        func move(_ spin: V, seconds: Double) {
            let from = stone.time
            stone.run(&air,spin,seconds:seconds)
            for (i,event) in stone.events.enumerated() {
                if case .turn(let points) = event { view.take(scroll.orbit(points),at:from+Double(i+1)/104) }
            }
            stone.events.removeAll()
        }
        func shows(_ turned: Double,_ tipped: Double,_ what: String) {
            precondition(apart(view.turned,turned) < 5 && apart(view.tipped,tipped) < 5,
                         "\(what), sensor \(up) \(gyro): view \(view.turned), \(view.tipped), wanted \(turned), \(tipped)")
        }
        func rest() { move(.zero,seconds:0.6) }

        move(V(0,0,45),seconds:2); rest(); shows(90,30,"turned a quarter")
        move(V(0,0,-45),seconds:2); rest(); shows(0,30,"turned back")
        // Over toward you, the whole way.
        move(V(45,0,0),seconds:4); rest(); shows(0,210,"tipped over")
        // Turning it while upside down still turns the model with the hand.
        move(V(0,0,45),seconds:2); rest(); shows(-90,210,"turned while upside down")
        move(V(0,0,-45),seconds:2); rest(); move(V(-45,0,0),seconds:4); rest(); shows(0,30,"brought back")
        // Over sideways shows the bottom too: the view goes over, without spinning on the way.
        (stone,air,view,scroll) = lifted()
        move(V(0,45,0),seconds:4); rest(); shows(180,210,"rolled over")
        precondition(view.travel.x < 260 && view.travel.y < 260,"spun \(view.travel) on the way, sensor \(up) \(gyro)")
        move(V(0,-45,0),seconds:4); rest(); shows(0,30,"rolled back")
        // Lying on its side, the view stays still.
        move(V(0,45,0),seconds:2); rest()
        let before = view.travel
        move(.zero,seconds:2)
        precondition(view.travel == before,"the view moves under a still stone")
    }

    #if canImport(AppKit)
    // What the Mac hands to the browser is what was meant, sideways and keys included.
    for e in [ViewScroll.Event(x:3,y:-7,flags:0),.init(x:-12,y:1,flags:ViewScroll.shift),.init(x:0,y:5,flags:ViewScroll.command)] {
        guard let made = Outputs.scrollEvent(e), let seen = NSEvent(cgEvent:made) else { preconditionFailure("no event") }
        precondition(seen.hasPreciseScrollingDeltas,"taken for a mouse wheel")
        precondition(seen.scrollingDeltaX == CGFloat(e.x) && seen.scrollingDeltaY == CGFloat(e.y),"\(e): \(seen.scrollingDeltaX), \(seen.scrollingDeltaY)")
        precondition(seen.modifierFlags.contains(.shift) == (e.flags == ViewScroll.shift))
        precondition(seen.modifierFlags.contains(.command) == (e.flags == ViewScroll.command))
    }
    print("PASS scroll events as macOS reads them")
    #endif
    print("PASS 3D Builds: profile, menu in and out, orbit, pan and zoom by scrolling, stone in hand")
}
