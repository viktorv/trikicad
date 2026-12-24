import SwiftUI
struct Editor:View {
    @ObservedObject var c:Controller
    var choice:Context { c.choice }
    var m:Mapping { c.prefs.map(choice) }
    func update(_ change:(inout Mapping)->Void) {
        var next = m; change(&next)
        if next.valid(choice) {c.prefs.maps[choice] = next; c.index = 0}
    }
    var body:some View {
        HStack(alignment:.top,spacing:22) {
            VStack(alignment:.leading,spacing:7) {
                Text("ПРОФИЛИ").font(.caption.bold()).tracking(1).foregroundStyle(.secondary).padding(.bottom,5)
                ForEach(Context.allCases,id:\.self) { item in
                    Button {c.choice = item; c.index = 0} label:{
                        HStack {
                            Image(systemName:c.prefs.map(item).tools[0].icon).frame(width:22)
                            Text(item.rawValue)
                            Spacer()
                        }.padding(9).background(choice == item ? sea.opacity(0.18):.clear,in:RoundedRectangle(cornerRadius:10))
                    }.buttonStyle(.plain)
                }
                Divider()
                Toggle("Подсказки у курсора",isOn:$c.prefs.hud)
                HStack {Slider(value:$c.prefs.dwell,in:0.6...3,step:0.1);Text(String(format:"%.1f с",c.prefs.dwell))}
                Text("Мёртвая зона · "+String(format:"%.1f°",c.prefs.dead)).font(.callout)
                Slider(value:$c.prefs.dead,in:0.5...4,step:0.25)
                if c.stone {
                    Text("Полный ход от себя · "+String(format:"%.1f°",c.prefs.pushFull)).font(.callout)
                    Slider(value:Binding(get:{c.prefs.pushFull},set:{c.prefs.push = $0}),in:3...12,step:0.5)
                    Text("Не больше наклона из калибровки.").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Toggle("Щелчок трекпада",isOn:$c.prefs.haptics)
                HStack {
                    Button("Режим") {c.pulse(.mode,test:true)}
                    Button("Действие") {c.pulse(.action,test:true)}
                }.controlSize(.small)
                Text("Чувствуется, только пока палец на трекпаде.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                Toggle("Звук",isOn:Binding(get:{c.prefs.sound == true},set:{c.prefs.sound = $0}))
            }.frame(width:181)
            Divider()
            VStack(alignment:.leading,spacing:11) {
                HStack {
                    Text(choice.rawValue).font(.title2.bold());Spacer()
                    Button("Сбросить профиль") { c.prefs.maps[choice] = nil; c.index = 0 }
                }
                if choice == .desktop {
                    Toggle("Включить во всех остальных приложениях",isOn:$c.prefs.desktop)
                }
                Text("Пункты меню").font(.headline)
                Text("Отмеченные встают в меню по кругу, начиная сверху. Первый включён при входе в программу.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                ForEach(m.tools+choice.tools.filter{!m.tools.contains($0)},id:\.self) { t in
                    HStack {
                        Toggle("",isOn:Binding(get:{m.tools.contains(t)},set:{ on in
                            update {v in if on {v.tools.append(t)} else {v.tools.removeAll{$0 == t}}}
                        })).labelsHidden().disabled(m.tools == [t])
                        Label(t.rawValue,systemImage:t.icon)
                        Spacer()
                        if let i = m.tools.firstIndex(of:t) {
                            Text(String(i+1)).foregroundStyle(.secondary)
                            Button {update { $0.tools.swapAt(i,i-1) }} label:{Image(systemName:"arrow.up")}.disabled(i == 0)
                            Button {update { $0.tools.swapAt(i,i+1) }} label:{Image(systemName:"arrow.down")}.disabled(i == m.tools.count-1)
                        }
                    }.frame(height:23)
                }
                Divider()
                if c.stone && choice.spatial {
                    Text("PALM D: клик берёт камень в руку, удержание открывает меню. Действие ниже есть в меню, и на столе, и в руке.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                } else {
                    Picker("Меню открывает",selection:Binding(get:{m.tapCycles},set:{v in update{$0.tapCycles = v}})) {
                        Text("Клик").tag(true); Text("Удержание 0,6 с").tag(false)
                    }.pickerStyle(.segmented)
                }
                Picker(c.stone && choice.spatial ? "Действие" : m.tapCycles ? "Удержание" : "Клик",selection:Binding(get:{m.action},set:{v in update{$0.action = v}})) {
                    ForEach(choice.actions,id:\.self){ a in Text(a.rawValue).tag(a) }
                }
                HStack {
                    Text("Скорость"); Slider(value:Binding(get:{m.speed},set:{v in update{$0.speed = v}}),in:0.25...2,step:0.05)
                    Text(String(format:"%.2f ×",m.speed)).monospacedDigit()
                }
                Spacer(minLength:0)
                Button { c.previewRing(choice) } label:{Label("Показать меню",systemImage:"circle.grid.cross")}
                    .buttonStyle(.borderedProminent).tint(sea).controlSize(.large)
                Text("Проверка без Triki: меню появляется у курсора на три секунды.").font(.callout).foregroundStyle(.secondary)
            }.frame(width:430)
        }.frame(height:580).tint(sea)
    }
}
struct Tray: View {
    @ObservedObject var c:Controller
    @Environment(\.openWindow) var openWindow
    var body:some View {
        Text(c.link)
        Text(c.paused ? "Пауза" : c.live ? c.currentTool : "PALM")
        Button("Открыть PALM") {openWindow(id:"main"); NSApp.activate(ignoringOtherApps:true)}
        Button(c.paused ? "Продолжить":"Пауза") {c.paused.toggle()}
        Button(c.active ? "Отключить":"Подключить") {if c.active {c.stop()} else {c.connect()}}
        Divider()
        Button("Завершить PALM") {c.stop(); NSApp.terminate(nil)}
    }
}
