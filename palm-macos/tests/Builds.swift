import Foundation
import simd
#if canImport(AppKit)
import AppKit
#endif

/// Reads scrolls the way the wheel handler of a 3D Builds view does. The browser turns a scroll
/// of x right and y down into negative deltas. A point of them counts 0.9 of a dragged point,
/// and the view orbits 0.0055 radians for each of those.
private struct Viewer {
    var turned = 0.0, tipped = 0.0 // degrees: the front toward the right, the top toward the user
    var moved = SIMD2<Double>.zero // points the model was panned: right, down
    var size = 1.0
    mutating func take(_ e: ViewScroll.Event?) {
        guard let e else { return }
        let deltaX = -Double(e.x), deltaY = -Double(e.y)
        if e.flags & ViewScroll.command != 0 {
            size /= exp(max(-0.35,min(0.35,deltaY*0.01))) // the view's factor is a distance
            return
        }
        // With no sideways part the view takes a scroll for a mouse wheel's, and zooms.
        precondition(deltaX != 0 && deltaY != 0, "\(e) could pass for a mouse wheel")
        // Two taken together, as browsers do once a frame, must stay under a wheel's notch of 40.
        precondition(abs(deltaX) < 20 && abs(deltaY) < 20, "\(e) could pass for a notch")
        if e.flags & ViewScroll.shift != 0 { moved -= SIMD2(deltaX,deltaY); return }
        turned += -deltaX*0.9*0.0055/radians
        tipped += -deltaY*0.9*0.0055/radians
    }
}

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

    // Two fingers orbit. Points are those a drag is counted in elsewhere: 0.008 radians each.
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

    // With Shift they pan, point for point.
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
    precondition(scroll.orbit(SIMD2(5,5))?.flags == 0 && scroll.pan(SIMD2(5,5))?.flags == ViewScroll.shift)

    // A stone turned in the hand turns the view as far, and put back it brings the view back.
    var stone = Held(); view = Viewer(); scroll = ViewScroll()
    let profile = sensorProfile()
    var air = Air(profile,pose:Pose(profile,heading:Heading()),bias:stone.bias)
    func follow() {
        for case .turn(let points) in stone.events { view.take(scroll.orbit(points)) }
        stone.events.removeAll()
    }
    stone.run(&air,seconds:0.3)
    stone.run(&air,V(0,0,45),seconds:2); follow() // counterclockwise seen from above
    precondition(abs(view.turned-90) < 4 && abs(view.tipped) < 4,"stone turned 90: view \(view.turned), \(view.tipped)")
    stone.run(&air,V(0,0,-45),seconds:2); stone.run(&air,seconds:0.5); follow()
    precondition(abs(view.turned) < 4,"stone back: view \(view.turned)")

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
