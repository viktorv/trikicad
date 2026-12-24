import Foundation
import simd

enum Grip:String,CaseIterable {
    case left = "Левая", right = "Правая"
    var side:String { self == .left ? "справа" : "слева" }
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
    var zoomsOnTurn:Bool { self == .orbit || self == .pan }
    var hint:String {
        switch self {
        case .pointer:return "Наклон задаёт скорость курсора"
        case .scroll:return "Наклон вперёд и назад или поворот"
        case .orbit:return "Наклон вращает модель, поворот меняет масштаб"
        case .pan:return "Наклон перемещает камеру, поворот меняет масштаб"
        case .zoom:return "Наклон вперёд приближает модель"
        case .timeline:return "Наклон вбок или поворот листает кадры"
        case .frame:return "Только поворот, наклон отключён"
        case .sculpt:return "Наведи курсор на модель, наклоняй и поворачивай"
        }
    }
}
enum Action:String,CaseIterable,Codable {
    case none = "Без действия", click = "Левый клик", fit = "Вписать модель", dictate = "Диктовка Handy", play = "Пуск / пауза", cut = "Разрезать · ⌘K", back = "Кадр назад", next = "Кадр вперёд"
}
enum Context:String,CaseIterable,Codable {
    case desktop = "Рабочий стол", cad = "SolidCraft", sculpt = "SculptForge", premiere = "Premiere Pro", capcut = "CapCut", video = "Resolve / Final Cut", chat = "Чаты"
    /// Apps with a model to turn, where a PALM D stone can be lifted.
    var spatial:Bool { self == .cad || self == .sculpt }
    static func match(_ bundle:String)->Context {
        let id = bundle.lowercased()
        switch Mode.forApp(id) {
        case .cad:return .cad
        case .sculpt:return .sculpt
        case .edit:return id.hasPrefix("com.adobe.premierepro") ? .premiere : id == "com.lemon.lvoverseas" ? .capcut : .video
        case .chat:return .chat
        default:return .desktop
        }
    }
    var tools:[Tool] {
        switch self {
        case .cad:return [.orbit,.pan,.zoom,.pointer]
        case .sculpt:return [.sculpt,.zoom,.pointer]
        case .desktop:return [.pointer,.scroll]
        case .chat:return [.scroll,.pointer]
        default:return [.timeline,.frame,.pointer,.scroll]
        }
    }
    var actions:[Action] {
        switch self {
        case .cad:return [.fit,.click,.none]
        case .sculpt,.desktop:return [.click,.none]
        case .chat:return [.dictate,.click,.none]
        default:return [.play,.back,.next]+(self == .premiere ? [.cut] : [])+[.click,.none]
        }
    }
    var defaults: Mapping {
        Mapping(tools:Array(tools.prefix(self == .cad ? 3 : self == .sculpt ? 1 : 2)), action:actions[0], tapCycles:self != .desktop && self != .chat)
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
    var summary:String { tapCycles ? "Клик → режим     0,6 с → "+action.rawValue : "Клик → "+action.rawValue+"     0,6 с → режим" }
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
    func map(_ c:Context)->Mapping {
        if let m = maps[c], m.valid(c) {return m}
        return c.defaults
    }
    func context(_ bundle:String,own:String)->Context? {
        guard !bundle.isEmpty, bundle != own, bundle != "com.apple.loginwindow" else {return nil}
        let c = Context.match(bundle)
        return c == .desktop && !desktop ? nil : c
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
    case mode = "Смена режима", action = "Действие"
    var pulses:[Int] {self == .mode ? [18] : [12,45,12]}
}
/// One item of the menu around the cursor.
enum Choice:Equatable {
    case tool(Tool), action(Action)
    /// The profile's tools, and its action where no gesture of its own reaches it.
    static func list(_ m:Mapping,lifts:Bool)->[Choice] {
        m.tools.map(Choice.tool) + (lifts && m.action != .none ? [.action(m.action)] : [])
    }
    var title:String {
        switch self {
        case .tool(let t):return t.rawValue
        case .action(let a):return a.rawValue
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
        }
    }
}
/// Items on a ring, clockwise from the top. Tilting toward one picks it; level keeps the pick.
struct Ring {
    let count:Int
    private(set) var pick:Int
    init(count:Int,current:Int) { self.count = count; pick = current }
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
