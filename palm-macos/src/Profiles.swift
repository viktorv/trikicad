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
    var hint:String {
        switch self {
        case .pointer:return "Наклон задаёт скорость курсора"
        case .scroll:return "Наклон вперёд и назад или поворот"
        case .orbit:return "Наклон вращает модель, поворот меняет масштаб"
        case .pan:return "Наклон перемещает камеру"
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
enum Press { case lift, cycle, act }
extension Mapping {
    /// Where a click lifts the stone into the hand, the profile's 0.6 s hold stays where it was
    /// and what its click did moves to a 1.5 s hold.
    func press(_ duration:Double,lifts:Bool)->Press {
        if lifts && duration < 0.6 { return .lift }
        let meant = !lifts ? duration : duration < 1.5 ? 1 : 0.1
        return cycle(meant) ? .cycle : .act
    }
}
struct Preferences:Codable {
    var maps = [Context:Mapping]()
    var desktop = false
    var hud = true
    var haptics = false
    var dwell = 1.3
    var dead = 1.5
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
