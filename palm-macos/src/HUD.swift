import SwiftUI
struct Badge:View {
    let title:String, text:String, icon:String
    var body:some View {
        HStack(spacing:14) {
            Image(systemName:icon).font(.system(size:22,weight:.medium)).foregroundStyle(foam)
                .frame(width:44,height:44).background(foam.opacity(0.13),in:Circle())
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:17,weight:.semibold)).foregroundStyle(.white)
                Text(text).font(.system(size:12)).foregroundStyle(.white.opacity(0.78)).lineLimit(2)
            }
            Spacer(minLength:0)
        }.padding(.horizontal,16).frame(width:355,height:84)
        .background(Color(red:0.045,green:0.16,blue:0.15).opacity(0.97),in:RoundedRectangle(cornerRadius:20))
    }
}
final class HUD {
    private var panel:NSPanel?
    private var hide:DispatchWorkItem?
    func show(_ title:String,_ text:String,_ icon:String,_ seconds:Double) {
        let pos = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where:{$0.frame.contains(pos)}) ?? NSScreen.main else {return}
        let area = screen.visibleFrame
        let p = panel ?? NSPanel(contentRect:NSRect(x:0,y:0,width:355,height:84),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel = p
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .floating
        p.ignoresMouseEvents = true; p.hidesOnDeactivate = false; p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        p.contentView = NSHostingView(rootView:Badge(title:title,text:text,icon:icon))
        let x = pos.x+385 > area.maxX ? pos.x-378 : pos.x+23
        let y = pos.y-108 < area.minY ? pos.y+22 : pos.y-103
        p.setFrameOrigin(NSPoint(x:max(area.minX+6,min(x,area.maxX-361)),y:max(area.minY+6,min(y,area.maxY-90))))
        p.orderFrontRegardless()
        hide?.cancel()
        let work = DispatchWorkItem { [weak p] in p?.orderOut(nil) }
        hide = work; DispatchQueue.main.asyncAfter(deadline:.now()+seconds,execute:work)
    }
}
/// The menu around the cursor: items on a ring, the picked one lit.
struct Wheel:View {
    let items:[Choice], pick:Int
    var body:some View {
        ZStack {
            Circle().fill(Color(red:0.045,green:0.16,blue:0.15).opacity(0.95)).frame(width:308,height:308)
            ForEach(items.indices,id:\.self) { i in
                let angle = Double(i)/Double(items.count)*2*Double.pi
                VStack(spacing:5) {
                    Image(systemName:items[i].icon).font(.system(size:19,weight:.medium))
                    Text(items[i].title).font(.system(size:11,weight:.semibold)).lineLimit(2).multilineTextAlignment(.center)
                }
                .frame(width:86,height:60)
                .background(i == pick ? sea : Color.white.opacity(0.09),in:RoundedRectangle(cornerRadius:14))
                .offset(x:CGFloat(sin(angle))*104,y:CGFloat(-cos(angle))*104)
            }
            Text("Tilt or point,\nthen click").font(.system(size:11)).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.65))
        }.frame(width:320,height:320).foregroundStyle(.white)
    }
}
/// Takes the trackpad or mouse over the menu, without taking the keyboard from the app under it.
private final class Pointed:NSHostingView<Wheel> {
    var over:((Int)->Void)?, chosen:((Int)->Void)?
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.options.contains(.mouseMoved) }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseMoved,.activeAlways,.inVisibleRect],owner:self))
    }
    private func item(_ event:NSEvent) -> Int? {
        let point = convert(event.locationInWindow,from:nil)
        let up = isFlipped ? bounds.midY-point.y : point.y-bounds.midY
        return Ring.item(at:SIMD2(Double(point.x-bounds.midX),Double(up)),count:rootView.items.count)
    }
    override func mouseMoved(with event:NSEvent) { if let i = item(event) { over?(i) } }
    override func mouseUp(with event:NSEvent) { if let i = item(event) { chosen?(i) } }
}
final class RingHUD {
    private var panel:NSPanel?
    private var view:Pointed?
    var over:((Int)->Void)?, chosen:((Int)->Void)?
    func show(_ items:[Choice],pick:Int) {
        let p = panel ?? NSPanel(contentRect:NSRect(x:0,y:0,width:320,height:320),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel = p
        p.isOpaque = false; p.backgroundColor = .clear; p.level = .floating
        // ignoresMouseEvents stays unset, so clicks on the clear corners reach the app underneath.
        p.hidesOnDeactivate = false; p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        // One view for the menu's life: a new one between press and release would lose the click.
        if let view { view.rootView = Wheel(items:items,pick:pick) }
        else {
            let fresh = Pointed(rootView:Wheel(items:items,pick:pick))
            fresh.over = { [weak self] in self?.over?($0) }
            fresh.chosen = { [weak self] in self?.chosen?($0) }
            view = fresh; p.contentView = fresh
        }
        if !p.isVisible { // it opens around the cursor and stays there
            let pos = NSEvent.mouseLocation
            let area = (NSScreen.screens.first(where:{$0.frame.contains(pos)}) ?? NSScreen.main)?.visibleFrame
            var x = pos.x-160, y = pos.y-160
            if let area { x = max(area.minX,min(x,area.maxX-320)); y = max(area.minY,min(y,area.maxY-320)) }
            p.setFrameOrigin(NSPoint(x:x,y:y))
            p.orderFrontRegardless()
        }
    }
    func hide() { panel?.orderOut(nil) }
}
