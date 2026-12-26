import Foundation
import simd

// Raw values are the names saved preferences hold. `title` is what the app shows.
enum Grip:String,CaseIterable {
    case left = "Левая", right = "Правая"
    var side:String { self == .left ? "on the right" : "on the left" }
    var title:String { self == .left ? "Left" : "Right" }
}
enum Tool:String,CaseIterable,Codable {
    case pointer = "Курсор", scroll = "Прокрутка", orbit = "Орбита", pan = "Панорама", zoom = "Зум", timeline = "Таймлайн", frame = "По кадрам", sculpt = "Камера"
    var icon:String {
        switch self {
        case .pointer:return "cursorarrow"
        case .scroll:return "arrow.up.arrow.down"
        case .orbit:return "rotate.3d"
        case .pan:return "hand.raised"
        case .zoom:return "magnifyingglass"
        case .timeline:return "film"
        case .frame:return "forward.frame"
        case .sculpt:return "cube"
        }
    }
    var title:String {
        switch self {
        case .pointer:return "Cursor"
        case .scroll:return "Scroll"
        case .orbit:return "Orbit"
        case .pan:return "Pan"
        case .zoom:return "Zoom"
        case .timeline:return "Timeline"
        case .frame:return "Frame by frame"
        case .sculpt:return "Camera"
        }
    }
    var zoomsOnTurn:Bool { self == .orbit || self == .pan }
    var hint:String {
        switch self {
        case .pointer:return "Tilt sets the cursor speed"
        case .scroll:return "Tilt forward and back, or turn"
        case .orbit:return "Tilt orbits the model, turn zooms"
        case .pan:return "Tilt pans the view, turn zooms"
        case .zoom:return "Tilt forward to zoom in"
        case .timeline:return "Tilt sideways or turn to step through frames"
        case .frame:return "Turn only, tilt is off"
        case .sculpt:return "Point at the model, then tilt and turn"
        }
    }
}
enum Action:String,CaseIterable,Codable {
    case none = "Без действия", click = "Левый клик", fit = "Вписать модель", dictate = "Диктовка Handy", play = "Пуск / пауза", cut = "Разрезать · ⌘K", back = "Кадр назад", next = "Кадр вперёд"
    var title:String {
        switch self {
        case .none:return "Nothing"
        case .click:return "Left mouse click"
        case .fit:return "Fit model to window"
        case .dictate:return "Voice input"
        case .play:return "Play / pause"
        case .cut:return "Cut · ⌘K"
        case .back:return "Previous frame"
        case .next:return "Next frame"
        }
    }
}
enum Context:String,CaseIterable,Codable {
    case desktop = "Рабочий стол", cad = "SolidCraft", sculpt = "SculptForge", blender = "Blender", builds = "3D Builds", premiere = "Premiere Pro", capcut = "CapCut", video = "Resolve / Final Cut", chat = "Чаты"
    /// Apps the view is moved in by messages to them, not by the mouse.
    var bridged:Bool { self == .cad || self == .blender }
    var title:String {
        switch self {
        case .desktop:return "Desktop"
        case .chat:return "Chat apps"
        default:return rawValue
        }
    }
    /// Apps with a model to turn, where a PALM D stone can be lifted.
    var spatial:Bool { bridged || self == .sculpt || self == .builds }
    /// Apps a 3D Builds view can be open in: Claude and web browsers. Whether one is on the screen
    /// cannot be seen from outside, so the menu is the way into its profile.
    static func shows3D(_ bundle:String)->Bool {
        ["com.anthropic.claudefordesktop","com.apple.safari","com.google.chrome","company.thebrowser.browser","org.mozilla.firefox","com.microsoft.edgemac","com.brave.browser"].contains(bundle.lowercased())
    }
    static func match(_ bundle:String)->Context {
        let id = bundle.lowercased()
        switch Mode.forApp(id) {
        case .cad:return .cad
        case .sculpt:return .sculpt
        case .blender:return .blender
        case .edit:return id.hasPrefix("com.adobe.premierepro") ? .premiere : id == "com.lemon.lvoverseas" ? .capcut : .video
        case .chat:return .chat
        default:return .desktop
        }
    }
    var tools:[Tool] {
        switch self {
        case .cad,.blender,.builds:return [.orbit,.pan,.zoom,.pointer]
        case .sculpt:return [.sculpt,.zoom,.pointer]
        case .desktop:return [.pointer,.scroll]
        case .chat:return [.scroll,.pointer]
        default:return [.timeline,.frame,.pointer,.scroll]
        }
    }
    var actions:[Action] {
        switch self {
        case .cad,.blender:return [.fit,.click,.none]
        case .sculpt:return [.click,.none]
        case .desktop:return [.click,.dictate,.none]
        case .chat,.builds:return [.dictate,.click,.none]
        default:return [.play,.back,.next]+(self == .premiere ? [.cut] : [])+[.click,.none]
        }
    }
    var defaults: Mapping {
        Mapping(tools:Array(tools.prefix(bridged || self == .builds ? 3 : self == .sculpt ? 1 : 2)), action:actions[0], tapCycles:self != .desktop && self != .chat)
    }
}
struct Mapping:Codable {
    var tools:[Tool]
    var action:Action
    var tapCycles:Bool
    var speed = 1.0
    func valid(_ c:Context)->Bool {
        !tools.isEmpty && Set(tools).count == tools.count && tools.allSatisfy(c.tools.contains) && c.actions.contains(action) && (0.25...2).contains(speed)
    }
    func next(_ t:Tool)->Tool {
        guard let i = tools.firstIndex(of:t) else {return tools[0]}
        return tools[(i+1)%tools.count]
    }
    func cycle(_ duration:Double)->Bool { (duration < 0.6) == tapCycles }
    var summary:String { tapCycles ? "Click → mode     0.6 s → "+action.title : "Click → "+action.title+"     0.6 s → mode" }
}
/// What a press of the button does.
enum Press { case lift, menu, act }
extension Mapping {
    /// Where a click lifts the stone into the hand, every hold opens the menu, which also has
    /// the profile's action. Elsewhere the profile says which gesture is which.
    func press(_ duration:Double,lifts:Bool)->Press {
        if lifts { return duration < 0.6 ? .lift : .menu }
        return cycle(duration) ? .menu : .act
    }
}
/// What a click of "Voice input" starts.
enum VoiceInput:String,Codable,CaseIterable {
    case handy, claude, codex, claudeCode
    var title:String {
        switch self {
        case .handy:return "Handy"
        case .claude:return "Claude app"
        case .codex:return "Codex app"
        case .claudeCode:return "Claude Code"
        }
    }
    /// What has to be set up on the other side.
    var note:String {
        switch self {
        case .handy:return "Handy has to be running."
        case .claude:return "In Claude turn on Settings, Desktop app, Quick write, Dictate anywhere. PALM holds Right ⌘ from one click to the next."
        case .codex:return "PALM holds Control-M, Codex's dictation key, from one click to the next. Check the key in Codex, Settings, Keyboard Shortcuts."
        case .claudeCode:return "In Claude Code type /voice tap once. PALM taps Space to start and to send. Terminals then count as chat apps."
        }
    }
    static let terminals:Set<String> = ["com.apple.terminal","com.googlecode.iterm2","com.mitchellh.ghostty","dev.warp.warp-stable","net.kovidgoyal.kitty","com.github.wez.wezterm"]
}
struct KeyStroke:Equatable {
    static let control:UInt64 = 0x40000, command:UInt64 = 0x100000
    let code:UInt16, down:Bool, flags:UInt64
    init(_ code:UInt16,down:Bool,_ flags:UInt64 = 0) { self.code = code; self.down = down; self.flags = flags }
}
/// The keys that start and stop voice input with one button.
struct Voice {
    private var held:(input:VoiceInput,since:Double)?
    /// A key is being held down for an app that listens while it is.
    var listening:Bool { held != nil }
    private static func keys(_ input:VoiceInput) -> [KeyStroke] {
        switch input {
        case .handy:return [] // told by its own command line
        case .claude:return [KeyStroke(54,down:true,KeyStroke.command)] // Right Command
        case .codex:return [KeyStroke(59,down:true,KeyStroke.control),KeyStroke(46,down:true,KeyStroke.control)] // Control-M
        case .claudeCode:return [KeyStroke(49,down:true),KeyStroke(49,down:false)] // a tap of Space
        }
    }
    /// One press of the button.
    mutating func toggle(_ input:VoiceInput,at time:Double) -> [KeyStroke] {
        let was = held?.input
        let ups = release()
        if was == input { return ups }
        if input == .claude || input == .codex { held = (input,time) }
        return ups+Self.keys(input)
    }
    /// Lets go of what is held, the last key first.
    mutating func release() -> [KeyStroke] {
        guard let input = held?.input else { return [] }
        held = nil
        let keys = Self.keys(input).reversed()
        return keys.enumerated().map { i,key in KeyStroke(key.code,down:false,i == keys.count-1 ? 0 : key.flags) }
    }
    /// A key is not left down for more than two minutes.
    mutating func expired(at time:Double) -> [KeyStroke] {
        guard let since = held?.since, time-since > 120 else { return [] }
        return release()
    }
}
struct Preferences:Codable {
    var maps = [Context:Mapping]()
    var desktop = false
    var hud = true
    var haptics = false
    var dwell = 1.3
    var dead = 1.5
    var sound:Bool?
    var push:Double?
    var pushFull:Double { push ?? 4 }
    var voice:VoiceInput?
    var voiceInput:VoiceInput { voice ?? .handy }
    func map(_ c:Context)->Mapping {
        if let m = maps[c], m.valid(c) {return m}
        return c.defaults
    }
    /// The profile for the app in front. `view3D` says the menu has gone into a 3D Builds view.
    func context(_ bundle:String,own:String,view3D:Bool = false)->Context? {
        guard !bundle.isEmpty, bundle != own, bundle != "com.apple.loginwindow" else {return nil}
        if voiceInput == .claudeCode && VoiceInput.terminals.contains(bundle.lowercased()) { return .chat }
        let c = Context.match(bundle)
        if c == .desktop && !desktop { return nil }
        return view3D && (c == .chat || c == .desktop) && Context.shows3D(bundle) ? .builds : c
    }
}
struct Pointer {
    var remainder = SIMD2<Double>.zero
    mutating func move(_ axes:SIMD2<Double>,dt:Double,gain:Double)->SIMD2<Double> {
        if axes == .zero {remainder = .zero; return .zero}
        remainder += SIMD2(axes.x,-axes.y)*(1250*gain*min(dt,0.05))
        let step = SIMD2(remainder.x.rounded(.towardZero),remainder.y.rounded(.towardZero))
        remainder -= step
        return step
    }
}
enum Feedback:String,Codable,CaseIterable {
    case mode = "Mode change", action = "Action"
    var pulses:[Int] {self == .mode ? [18] : [12,45,12]}
}
/// One item of the menu around the cursor.
enum Choice:Equatable {
    case tool(Tool), action(Action), enter3D, leave3D
    /// The profile's tools, its action where no gesture of its own reaches it, and the way into
    /// or out of a 3D Builds view.
    static func list(_ m:Mapping,lifts:Bool,view:Choice? = nil)->[Choice] {
        m.tools.map(Choice.tool) + (lifts && m.action != .none ? [.action(m.action)] : []) + (view.map { [$0] } ?? [])
    }
    static func view(in context:Context,app bundle:String)->Choice? {
        if context == .builds { return .leave3D }
        return (context == .chat || context == .desktop) && Context.shows3D(bundle) ? .enter3D : nil
    }
    var title:String {
        switch self {
        case .tool(let t):return t.title
        case .action(let a):return a.title
        case .enter3D:return Context.builds.title
        case .leave3D:return "Leave 3D"
        }
    }
    var icon:String {
        switch self {
        case .tool(let t):return t.icon
        case .action(.fit):return "viewfinder"
        case .action(.click):return "cursorarrow.click"
        case .action(.dictate):return "mic"
        case .action(.play):return "playpause"
        case .action(.cut):return "scissors"
        case .action(.back):return "backward.frame"
        case .action:return "forward.frame"
        case .enter3D:return "cube.transparent"
        case .leave3D:return "arrow.uturn.backward"
        }
    }
}
/// Items on a ring, clockwise from the top. Tilting toward one picks it; level keeps the pick.
struct Ring {
    let count:Int
    private(set) var pick:Int
    init(count:Int,current:Int) { self.count = count; pick = current }
    /// The item under a pointer so many points right of and above the middle, if any.
    static func item(at offset:SIMD2<Double>,count:Int) -> Int? {
        let radius = simd_length(offset)
        guard count > 0, radius > 50, radius < 160 else { return nil }
        let turns = atan2(offset.x,offset.y)/(2*Double.pi)
        return (Int((turns*Double(count)).rounded())+count) % count
    }
    mutating func tilt(_ axes:SIMD2<Double>) {
        guard count > 0, simd_length(axes) > 0.15 else { return }
        let turns = atan2(axes.x,axes.y)/(2*Double.pi)
        pick = (Int((turns*Double(count)).rounded())+count) % count
    }
}
/// A button held still: true once, when it has been down this long.
struct Hold {
    private var since:Double?, spent = false
    mutating func reached(_ seconds:Double,held:Bool,turned:Double,at time:Double)->Bool {
        guard held else { since = nil; spent = false; return false }
        let start = since ?? time
        since = start
        if abs(turned) > 8 { spent = true } // turning a held stone sets it straight instead
        guard !spent, time-start >= seconds else { return false }
        spent = true
        return true
    }
}
