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
