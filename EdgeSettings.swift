import AppKit

final class DisplayMap:NSView {
    override var isFlipped:Bool {true}
    var screens=[Monitor](),portals=[Portal](),chosen:String?
    var choose:((Int)->Void)?
    private func project(_ rect:CGRect)->CGRect {
        let all=screens.reduce(CGRect.null){$0.union($1.box)}
        let scale=min((bounds.width-16)/all.width,(bounds.height-16)/all.height)
        return CGRect(x:bounds.midX+(rect.minX-all.midX)*scale,y:bounds.midY+(rect.minY-all.midY)*scale,
                      width:rect.width*scale,height:rect.height*scale)
    }
    override func mouseDown(with event:NSEvent) {
        let p=convert(event.locationInWindow,from:nil)
        if let i=screens.firstIndex(where:{project($0.box).contains(p)}) {choose?(i)}
    }
    override func draw(_ dirtyRect:NSRect){
        NSColor.quaternaryLabelColor.withAlphaComponent(0.07).setFill()
        NSBezierPath(roundedRect:bounds,xRadius:9,yRadius:9).fill()
        for (i,screen) in screens.enumerated() {
            let r=project(screen.box).insetBy(dx:1.5,dy:1.5)
            guard r.width>1,r.height>1 else{continue}
            let path=NSBezierPath(roundedRect:r,xRadius:4,yRadius:4)
            (chosen==screen.id ? NSColor.controlAccentColor.withAlphaComponent(0.22):NSColor.tertiaryLabelColor.withAlphaComponent(0.15)).setFill()
            path.fill()
            (chosen==screen.id ? NSColor.controlAccentColor:NSColor.tertiaryLabelColor).setStroke()
            path.stroke()
            let number=NSAttributedString(string:String(i+1),attributes:[.font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:NSColor.labelColor])
            let size=number.size()
            if size.width<=r.width && size.height<=r.height {number.draw(at:CGPoint(x:r.midX-size.width/2,y:r.midY-size.height/2))}
        }
        NSColor.systemGreen.setStroke()
        for portal in portals {
            let r=project(portal.stripe(0))
            let line=NSBezierPath()
            line.lineWidth=3.5;line.lineCapStyle = .round
            line.move(to:r.origin);line.line(to:CGPoint(x:r.maxX,y:r.maxY));line.stroke()
        }
    }
}
final class EdgeSettings {
    let display=NSPopUpButton(),side=NSPopUpButton(),lower=NSPopUpButton(),upper=NSPopUpButton()
    let enabled=NSButton(checkboxWithTitle:"启用边缘跨屏",target:nil,action:nil)
    let hint=NSButton(checkboxWithTitle:"靠近时提示外沿",target:nil,action:nil)
    let corners=NSButton(checkboxWithTitle:"避开屏幕四角",target:nil,action:nil)
    let takeover=NSButton(checkboxWithTitle:"平板本地鼠标点击接管",target:nil,action:nil)
    let note=NSTextField(labelWithString:""),map=DisplayMap()
    var hostViews=[NSView]()
    func install(_ owner:Tool,_ add:(NSView,Int,Int,Int,Int)->Void){
        func place(_ v:NSView,_ x:Int,_ y:Int,_ w:Int,_ h:Int=26){
            hostViews.append(v);add(v,x,y,w,h)
        }
        func label(_ text:String,_ x:Int,_ y:Int,_ w:Int){
            let l=NSTextField(labelWithString:text);l.textColor = .secondaryLabelColor
            place(l,x,y,w,21)
        }
        for item in [enabled,hint,corners,takeover] {
            item.target=owner;item.action=#selector(Tool.switchPreference(_:))
        }
        for item in [display,side,lower,upper] {
            item.target=owner;item.action=#selector(Tool.routeChanged(_:))
        }
        side.addItems(withTitles:Side.allCases.map{$0.title+"外沿"})
        lower.addItems(withTitles:stride(from:0,to:100,by:5).map{"\($0)%"})
        upper.addItems(withTitles:stride(from:5,through:100,by:5).map{"\($0)%"})
        map.toolTip="点屏幕编号指定入口，绿色线段为可跨屏区域"
        place(enabled,22,326,155);place(corners,202,326,143);place(hint,355,326,167)
        place(map,22,179,185,137)
        label("屏幕",222,286,48);place(display,269,284,248)
        label("方向",222,247,48);place(side,269,245,123)
        place(owner.rates,393,245,124)
        label("范围",222,208,48);place(lower,269,206,107);label("至",385,208,25);place(upper,409,206,108)
        note.font = .systemFont(ofSize:12)
        place(note,22,143,494,24)
        add(takeover,22,92,210,27)
        let esc=NSTextField(labelWithString:"平板按 Esc 始终可收回控制")
        esc.font = .systemFont(ofSize:12);esc.textColor = .secondaryLabelColor
        add(esc,239,93,276,22)
        takeover.toolTip="开启后，平板本地第一次点击只收回控制，第二次点击才操作内容。关闭后，主机控制期间忽略本地鼠标。平板键鼠始终不会反向控制主机。"
    }
}
extension Tool {
    var canCross:Bool {edgesEnabled && (!route.direction.vertical || supportsVertical) && !portals.isEmpty}
    func loadDisplays(){
        screens=NSScreen.screens.compactMap { screen in
            guard let number=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else{return nil}
            let id=number.uint32Value
            let uuid=CGDisplayCreateUUIDFromDisplayID(id).map{CFUUIDCreateString(nil,$0.takeRetainedValue()) as String}
            return Monitor(id:uuid ?? "display-\(id)",name:screen.localizedName,box:CGDisplayBounds(id))
        }
        let key=layoutID(screens)
        if layoutKey==key {renderEdges();return}
        if remote {releaseControl()}
        layoutKey=key
        let decoder=JSONDecoder()
        if let saved=[layoutKey,"lastRoute"].compactMap({prefs.data(forKey:$0)})
            .compactMap({try? decoder.decode(Route.self,from:$0)}).first(where:{$0.valid}) {
            route=saved
        } else {
            route=Route(side:prefs.bool(forKey:"left") ? -1:1)
            if prefs.string(forKey:"lastRole") != nil || prefs.object(forKey:"left") != nil {
                route.lower=0;route.upper=100
            }
            if let data=try? JSONEncoder().encode(route){prefs.set(data,forKey:"lastRoute")}
        }
        rebuildEdges()
    }
    func rebuildEdges() {
        hideHints()
        portals=Portal.build(screens,route,protectCorners:protectCorners)
        rearm()
        renderEdges()
    }
    func renderEdges(){
        guard panel != nil else{return}
        let ui=edgeUI
        ui.enabled.state=edgesEnabled ? .on:.off
        ui.corners.state=protectCorners ? .on:.off
        ui.hint.state=hintEnabled ? .on:.off
        ui.takeover.state=localTakeover ? .on:.off
        ui.takeover.isEnabled=role != "host"
        for item in ui.hostViews {if let control=item as? NSControl,control !== ui.enabled {control.isEnabled=edgesEnabled && !receiver}}
        ui.enabled.isEnabled = !receiver
        ui.map.choose = { [weak self] i in
            guard let self,self.edgesEnabled,!self.receiver else{return}
            self.edgeUI.display.selectItem(at:i+1)
            self.routeChanged(self.edgeUI.display)
        }
        let index=screens.firstIndex{$0.id==route.screen}
        let missing=route.screen != nil && index==nil
        ui.display.removeAllItems()
        ui.display.addItem(withTitle:"自动适应所有屏幕")
        for (i,d) in screens.enumerated() {ui.display.addItem(withTitle:"\(i+1)  \(d.name)")}
        if missing {ui.display.addItem(withTitle:"指定屏幕已断开")}
        ui.display.selectItem(at:missing ? screens.count+1:(index.map{$0+1} ?? 0))
        ui.side.selectItem(at:Side.allCases.firstIndex(of:route.direction)!)
        ui.lower.selectItem(at:route.lower/5);ui.upper.selectItem(at:route.upper/5-1)
        ui.map.screens=screens;ui.map.chosen=route.screen
        ui.map.portals=edgesEnabled && !receiver && (!online || canCross) ? portals:[]
        ui.map.needsDisplay=true
        ui.note.textColor = .secondaryLabelColor
        if receiver {ui.note.stringValue="请在主机设置跨屏位置。平板键鼠只控制平板。"}
        else if !edgesEnabled {ui.note.stringValue="跨屏已关闭，不影响设备连接。"}
        else if missing {ui.note.stringValue="指定屏幕已断开。跨屏暂停，可重新选择屏幕或切回自动。"}
        else if portals.isEmpty {ui.note.stringValue="这段边缘被相邻屏幕挡住，请更换方向或调整范围。"}
        else if online && route.direction.vertical && !supportsVertical {ui.note.stringValue="上下跨屏需要平板升级到 0.4.0。左右方向仍可用。"}
        else {ui.note.stringValue="点图中屏幕可指定入口。绿线是可用外沿，范围从"+(route.direction.vertical ? "左向右":"上向下")+"计算。"}
        if !receiver && edgesEnabled && (missing || portals.isEmpty || (online && !canCross)) {ui.note.textColor = .systemOrange}
    }
    @objc func routeChanged(_ sender:NSPopUpButton){
        let ui=edgeUI
        if sender===ui.display {
            let i=sender.indexOfSelectedItem-1
            guard i<screens.count else{renderEdges();return}
            route.screen=i<0 ? nil:screens[i].id
        } else if sender===ui.side {
            route.side=Side.allCases[sender.indexOfSelectedItem].rawValue
        } else if sender===ui.lower {
            route.lower=sender.indexOfSelectedItem*5
            route.upper=max(route.upper,route.lower+5)
        } else {
            route.upper=(sender.indexOfSelectedItem+1)*5
            route.lower=min(route.lower,route.upper-5)
        }
        if let encoded=try? JSONEncoder().encode(route){
            prefs.set(encoded,forKey:layoutKey);prefs.set(encoded,forKey:"lastRoute")
        }
        if remote && !receiver {releaseControl()}
        rebuildEdges()
    }
    @objc func switchPreference(_ sender:NSButton){
        let value=sender.state == .on
        if sender===edgeUI.takeover {localTakeover=value;prefs.set(value,forKey:"localTakeover");return}
        if sender===edgeUI.enabled {edgesEnabled=value;prefs.set(value,forKey:"edgesEnabled")}
        if sender===edgeUI.hint {hintEnabled=value;prefs.set(value,forKey:"edgeHint")}
        if sender===edgeUI.corners {protectCorners=value;prefs.set(value,forKey:"protectCorners")}
        if remote && !receiver {releaseControl()}
        rebuildEdges()
    }
    func hideHints(){
        for w in hintWindows {w.orderOut(nil)}
        hintWindows.removeAll()
    }
    func updateHints(_ p:CGPoint){
        guard hintEnabled else{return}
        let near=portals.contains{ $0.stripe(40).contains(p) && abs($0.side.edge($0.display.box)-$0.side.axis(p))>3 }
        if !near {if !hintWindows.isEmpty {hideHints()};return}
        guard hintWindows.isEmpty else{return}
        let h=CGDisplayBounds(CGMainDisplayID()).height
        for portal in portals {
            var r=portal.stripe(3);r.origin.y=h-r.maxY
            let w=NSWindow(contentRect:r,styleMask:.borderless,backing:.buffered,defer:false)
            w.backgroundColor = .systemGreen;w.alphaValue=0.75;w.level = .statusBar
            w.hasShadow=false;w.ignoresMouseEvents=true;w.isReleasedWhenClosed=false
            w.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
            w.orderFrontRegardless();hintWindows.append(w)
        }
    }
}
