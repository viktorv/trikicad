import SwiftUI
import ApplicationServices
import simd

let sea = Color(red:0.14,green:0.58,blue:0.51)
let foam = Color(red:0.59,green:0.94,blue:0.82)

/// The stone as it lies now, seen from where the user sits.
struct StonePicture: View {
    let pose: Pose?
    private func paint(_ shape: Stone3D.Shape) -> Color {
        let tone: (Double,Double,Double)
        switch shape.part {
        case .body: tone = (0.82,0.83,0.80)
        case .base: tone = (0.13,0.50,0.39)
        case .sole: tone = (0.30,0.33,0.34)
        case .ring: tone = (0.96,0.96,0.93)
        case .button: tone = (0.16,0.60,0.46)
        case .mark: return foam
        }
        return Color(red:tone.0*shape.light,green:tone.1*shape.light,blue:tone.2*shape.light)
    }
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width,size.height)/(2*Stone3D.reach)
            for shape in Stone3D.picture({ pose?.place($0) ?? $0 }) {
                var path = Path()
                path.addLines(shape.points.map { CGPoint(x:size.width/2+$0.x*scale,y:size.height/2-$0.y*scale) })
                path.closeSubpath()
                context.fill(path,with:.color(paint(shape)))
                context.stroke(path,with:.color(paint(shape)),lineWidth:0.6) // closes the seams between facets
            }
        }
    }
}
struct Dial: View {
    @ObservedObject var c: Controller
    /// What the drawing says in words: the model's side while in the hand, else where the nose points.
    private var label: String {
        guard let pose = c.shown else { return "Connect and calibrate to bring the stone to life." }
        if c.flying { return "In your hand · model seen from the "+Face.seen(pose.view).rawValue }
        let turned = c.nose - (c.nose/360).rounded()*360
        return abs(turned) < 10 ? "On the desk · nose toward the screen" : String(format:"On the desk · nose turned %.0f° %@",abs(turned),turned > 0 ? "right" : "left")
    }
    var body: some View {
        VStack(spacing:16) {
            HStack {
                Text(c.stone ? "STONE" : "MOTION").font(.caption.bold()).tracking(1.5)
                Spacer()
                Circle().fill(c.held ? foam : Color.white.opacity(0.23)).frame(width:10,height:10)
                Text(c.held ? "Pressed" : "Button").font(.caption)
            }
            ZStack {
                if c.stone {
                    StonePicture(pose:c.shown).opacity(c.shown == nil ? 0.45 : 1)
                    if c.felt > 0 {
                        Text(c.felt == 1 ? "1 tap" : "\(c.felt) taps").font(.title3.bold())
                            .padding(.horizontal,14).padding(.vertical,6).background(foam.opacity(0.25),in:Capsule())
                            .frame(maxHeight:.infinity,alignment:.bottom)
                    }
                    if simd_length(c.axes) > 0 {
                        Circle().fill(foam).frame(width:14).offset(x:c.axes.x*88,y:-c.axes.y*88)
                    }
                } else {
                ForEach([68.0,130,194],id: \.self) { d in Circle().stroke(.white.opacity(0.17)).frame(width:d) }
                ForEach(0..<36,id: \.self) { i in
                    Capsule().fill(.white.opacity(i%9 == 0 ? 1:0.35)).frame(width:1.5,height:i%9 == 0 ? 11:4).offset(y:-103).rotationEffect(.degrees(Double(i)*10))
                }
                Circle().trim(from:0,to:min(1,abs(c.spin)/180)).stroke(foam,style:StrokeStyle(lineWidth:3,lineCap:.round))
                    .frame(width:224).scaleEffect(x:c.spin < 0 ? -1:1,y:1).rotationEffect(.degrees(-90))
                Image(systemName:"chevron.up").font(.caption.bold()).offset(y:-80).rotationEffect(.degrees(c.nose))
                Circle().fill(foam.opacity(0.15)).frame(width:36)
                    .overlay(Circle().fill(c.ready ? foam:.gray).frame(width:16))
                    .offset(x:c.axes.x*88,y:-c.axes.y*88)
                }
            }.frame(width:228,height:228)
            if c.stone {
                Text(label)
                    .font(.headline).frame(maxWidth:.infinity)
            }
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("Tilt").font(.caption).opacity(0.7)
                    Text(String(format:"%.1f°",c.degrees))
                }
                Spacer()
                VStack(alignment:.trailing,spacing:4) {
                    Text("Turning").font(.caption).opacity(0.7)
                    Text(String(format:"%+.0f°/s",c.spin))
                }
            }.font(.title2.monospacedDigit())
            Divider().overlay(.white.opacity(0.2))
            Text(!c.detail.isEmpty ? c.detail : c.stone ? "Drawing doesn't match the stone? Point its nose at the screen and press Set Zero." : "After calibration the dot shows the tilt.")
                .font(.callout).frame(maxWidth:.infinity,minHeight:38,alignment:.leading).foregroundStyle(foam)
        }.padding(22).foregroundStyle(.white).frame(width:282)
        .background(LinearGradient(colors:[Color(red:0.08,green:0.26,blue:0.24),Color(red:0.045,green:0.14,blue:0.14)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
    }
}
struct Main: View {
    @ObservedObject var c:Controller
    func open(_ url:String) { if let url = URL(string:url) { NSWorkspace.shared.open(url) } }
    func askAccess() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:12) {
                Image(systemName:"gyroscope").font(.largeTitle).foregroundStyle(sea)
                VStack(alignment:.leading) {
                    Text("PALM").font(.title.bold())
                    HStack {
                        Circle().fill(c.live ? sea : .secondary).frame(width:7,height:7); Text(c.link).foregroundStyle(.secondary)
                        if let level = c.battery {
                            Label("\(level) %",systemImage:Battery.symbol(level)).foregroundStyle(.secondary).help("Battery level, as Triki reports it")
                        }
                    }
                }
                Spacer()
                Picker("",selection:$c.editing) {
                    Text("Device").tag(false); Text("Apps").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:178).disabled(c.wizard != nil)
                Button(c.paused ? "Resume":"Pause") { c.paused.toggle() }.disabled(!c.live || c.wizard != nil)
                Button(c.active && !c.asleep ? (c.live ? "Disconnect":"Stop looking"):"Connect") { if c.active && !c.asleep { c.stop() } else { c.connect() } }
                    .buttonStyle(.borderedProminent).tint(sea)
            }.controlSize(.large)
            if c.editing { Editor(c:c) } else { HStack(alignment:.top,spacing:24) {
                Dial(c:c)
                VStack(alignment:.leading,spacing:14) {
                    if !c.trusted {
                        VStack(alignment:.leading,spacing:5) {
                            Label("No Accessibility permission: cursor, scrolling and clicks don't work.",systemImage:"exclamationmark.triangle.fill")
                                .font(.callout.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                            Text("If PALM is already in the list, remove it with the “−” button and add it again.").font(.caption).foregroundStyle(.secondary)
                            Button("Open Accessibility settings") { askAccess() }
                        }
                    }
                    if !c.stone {
                        Picker("Hand",selection:$c.grip) {
                            ForEach(Grip.allCases,id:\.self) {g in Text(g.title).tag(g)}
                        }.pickerStyle(.segmented).disabled(c.wizard != nil)
                        Text("Button "+c.grip.side+" · Calibrate each hand separately").font(.caption).foregroundStyle(.secondary)
                    }
                    Picker("Enclosure",selection:$c.mount) {
                        Text("One").tag("One"); Text("v6").tag("v6"); Text("PALM D").tag("PALM D"); Text("Other").tag("Другой")
                    }.pickerStyle(.segmented).disabled(c.wizard != nil)
                    if c.stone {
                        Text("One calibration serves both hands. On the desk, hold the button and turn the stone to straighten it without zooming. In SolidCraft, Blender and SculptForge a click lifts the stone into your hand and the model turns with it; another click returns it to the desk. Two taps on the stone lift it too, and set down and tapped twice it goes back. SculptForge ignores sideways lean. A hold opens the menu, on the desk and in the hand.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }
                    if let w = c.wizard {
                        Text("Calibration  ·  \(w.step+1) of \(w.steps.count)").foregroundStyle(.secondary)
                        HStack(spacing:5) {
                            ForEach(0..<w.steps.count,id:\.self) { i in Capsule().fill(i <= w.step ? sea:Color.secondary.opacity(0.2)).frame(height:4) }
                        }
                        Text(w.steps[w.step]).font(.title.bold())
                        Text(w.hint).frame(minHeight:44,alignment:.topLeading).fixedSize(horizontal:false,vertical:true)
                        ProgressView(value:c.progress ?? 0).tint(sea)
                        Text(!c.ready ? "Leave the "+c.thing+" still for a second." : c.hint.isEmpty ? "Press Record with the Mac's mouse. Don't touch the Triki button." : c.hint)
                            .foregroundStyle(c.hint.isEmpty ? Color.secondary : Color.orange).frame(minHeight:52,alignment:.topLeading)
                        HStack {
                            Button(c.progress != nil ? "Recording…" : "Record") { c.record() }
                                .buttonStyle(.borderedProminent).tint(sea).disabled(!c.ready || c.progress != nil)
                            Button("Start over") { c.zero() }
                            Button("Cancel") { c.cancel() }
                        }.controlSize(.large)
                    } else {
                        HStack {
                            Label(c.profile != nil ? "Calibrated":"Not calibrated",systemImage:c.profile != nil ? "checkmark.circle.fill":"scope").font(.headline)
                            Spacer()
                            Button("Set Zero") { c.recenter() }.disabled(!c.live)
                        }
                        Text(c.status).foregroundStyle(.secondary).frame(minHeight:35,alignment:.topLeading)
                        Button(c.profile == nil ? "Calibrate":"Recalibrate") { c.calibrate() }
                            .buttonStyle(.borderedProminent).tint(sea).controlSize(.large).disabled(!c.live)
                        Divider()
                        Picker("Control",selection:$c.mode) {
                            Text("Auto").tag(Mode.automatic)
                            Text("Monitor only").tag(Mode.monitor)
                        }.pickerStyle(.segmented)
                        Text(c.mode == .monitor ? "Sensor readings only. No commands are sent." : c.prefs.desktop ? "Follows the active app, and controls the desktop." : "Follows the active app. For a cursor everywhere, turn on Desktop under Apps.")
                            .font(.callout).foregroundStyle(.secondary).frame(minHeight:33,alignment:.topLeading)
                        HStack {
                            Text("Sensitivity"); Spacer()
                            Text(String(format:"%.2f ×",c.gain)).monospacedDigit()
                        }
                        Slider(value:$c.gain,in:0.25...2,step:0.05).tint(sea)
                        Button("Reset to 1 ×") { c.gain = 1 }.buttonStyle(.link)
                        Divider()
                        if c.stone {
                            Toggle("Taps on the stone",isOn:Binding(get:{c.prefs.taps != false},set:{c.prefs.taps = $0}))
                            Text("On the desk: two taps take the stone into your hand, three start or stop voice input.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        Toggle("Sleep after 10 min idle",isOn:Binding(get:{c.prefs.sleeps != false},set:{c.prefs.sleeps = $0}))
                    }
                    Spacer(minLength:0)
                }.frame(width:365).padding(.top,5)
            }.fixedSize(horizontal:false,vertical:true) }
            Divider()
            HStack {
                Label(c.bridgeStatus,systemImage:"cube")
                Spacer()
                // In the window too: a crowded menu bar can hide PALM's icon.
                Button(c.recording ? "Stop recording" : "Record taps") { if c.recording { c.endRecording() } else { c.recordTaps() } }.disabled(!c.live)
                Button("Blender add-on") { c.showAddOn() }.help("For Blender: drag the file onto its window")
                if c.prefs.voiceInput == .handy || c.prefs.voiceInput == .app {
                    Button("Handy") { NSWorkspace.shared.open(URL(fileURLWithPath:"/Applications/Handy.app")) }
                }
                Button(c.trusted ? "Accessibility ✓":"Accessibility…") { askAccess() }
                Button { open("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") } label: { Image(systemName:"antenna.radiowaves.left.and.right") }.help("Bluetooth settings")
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(24).frame(width:724).fixedSize(horizontal:false,vertical:true).background(Color(nsColor:.windowBackgroundColor))
    }
}
@main struct PalmApp:App {
    @StateObject private var c = Controller()
    var body: some Scene {
        Window("PALM",id:"main") { Main(c:c) }
            .windowResizability(.contentSize)
        MenuBarExtra("PALM",systemImage:c.paused ? "pause.circle" : "gyroscope") { Tray(c:c) }
    }
}
