import AppKit
import Network
final class ConnectionButton:NSButton {
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
}
extension Tool {
    func editMenu(){
        let main=NSMenu()
        let appItem=main.addItem(withTitle:"云飞键鼠",action:nil,keyEquivalent:"")
        let am=NSMenu();appItem.submenu=am
        am.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let ed=main.addItem(withTitle:"编辑",action:nil,keyEquivalent:"")
        let m=NSMenu();ed.submenu=m
        for (title,sel,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")]{
            m.addItem(withTitle:title,action:NSSelectorFromString(sel),keyEquivalent:key)
        }
        NSApp.mainMenu=main
    }
    @objc func settings(){
        if panel == nil {
            let w=NSWindow(contentRect:NSRect(x:0,y:0,width:538,height:568),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
            w.title="云飞键鼠  ·  "+(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
            w.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
            w.isReleasedWhenClosed=false;w.center()
            panel=w
            func add(_ v:NSView,_ x:Int,_ y:Int,_ width:Int,_ height:Int=28){
                v.frame=NSRect(x:x,y:y,width:width,height:height);w.contentView?.addSubview(v)
            }
            func button(_ name:String,_ action:Selector,_ x:Int,_ y:Int,_ width:Int){
                let b=NSButton(title:name,target:self,action:action);add(b,x,y,width,32)
            }
            summary.font = .systemFont(ofSize:16,weight:.semibold)
            add(summary,22,520,492,32)
            button("主机 · 发现平板",#selector(connectPeer),18,480,175)
            button("平板 · 等待主机",#selector(listen),195,480,175)
            connectionButton.bezelStyle = .rounded
            connectionButton.target=self;connectionButton.action=#selector(toggleConnection)
            add(connectionButton,372,480,148,32)
            add(NSTextField(labelWithString:"本机地址"),22,439,70)
            ipLabel.isSelectable=true;ipLabel.lineBreakMode = .byTruncatingTail
            add(ipLabel,96,439,330)
            button("复制",#selector(copyIP),443,439,77)
            address.placeholderString="自动发现失败时，可粘贴平板 IPv4"
            add(address,22,404,391)
            button("直连",#selector(direct),417,402,103)
            let separator=NSBox();separator.boxType = .separator;add(separator,22,380,494,1)
            let title=NSTextField(labelWithString:"主机跨屏")
            title.font = .systemFont(ofSize:14,weight:.semibold);add(title,22,352,255,24)
            rates.addItems(withTitles:[50,75,100,125,150,200].map{"移速 \($0)%"})
            rates.target=self;rates.action=#selector(changeSpeed)
            edgeUI.install(self,add)
            let rule=NSBox();rule.boxType = .separator;add(rule,22,130,494,1)
            showIcon.target=self;showIcon.action=#selector(toggleIcon)
            add(showIcon,22,64,215)
            let hiddenNote=NSTextField(labelWithString:"隐藏后，重新打开应用即可进入设置")
            hiddenNote.font = .systemFont(ofSize:12);hiddenNote.textColor = .secondaryLabelColor
            add(hiddenNote,239,62,279)
            add(NSTextField(labelWithString:"主机  ⌃⌥Esc 收回   ·   ⌃⌥, 设置"),22,16,277)
            button("忘记配对",#selector(forget),305,17,120)
            button("退出",#selector(quit),428,17,92)
        }
        refresh()
        guard let w=panel else{return}
        if w.isMiniaturized {w.deminiaturize(nil)}
        if !NSScreen.screens.contains(where:{$0.visibleFrame.intersection(w.frame).height>80 && $0.visibleFrame.intersection(w.frame).width>160}){w.center()}
        NSApp.activate(ignoringOtherApps:true)
        w.makeKeyAndOrderFront(nil)
        w.orderFrontRegardless()
        if let sheet=w.attachedSheet,sheet.canBecomeKey {sheet.makeKeyAndOrderFront(nil)}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18){[weak w] in
            guard let w,w.isVisible,!w.isMiniaturized,w.attachedSheet==nil,!w.isKeyWindow else{return}
            NSApp.activate(ignoringOtherApps:true)
            w.makeKeyAndOrderFront(nil)
        }
    }
    @objc func openSettingsFromMenu(){
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12){self.settings()}
    }
    func setupStatusMenu(){
        let menu=NSMenu()
        menu.autoenablesItems=false
        stateItem.isEnabled=false
        menu.addItem(stateItem)
        menu.addItem(.separator())
        connectionItem.target=self;connectionItem.action=#selector(toggleConnection)
        menu.addItem(connectionItem)
        let settingsItem=menu.addItem(withTitle:"设置…",action:#selector(openSettingsFromMenu),keyEquivalent:",")
        settingsItem.target=self
        menu.addItem(.separator())
        menu.addItem(withTitle:"退出云飞键鼠",action:#selector(quit),keyEquivalent:"q").target=self
        bar.menu=menu
    }
    func refresh(){
        summary.stringValue=status+(online && !receiver && rtt != "—" ? "   "+rtt+" ms":"")
        summary.textColor=online ? .systemGreen:.labelColor
        stateItem.title=status
        connectionItem.title=connectionTitle
        connectionButton.title=connectionTitle
        ipLabel.stringValue=addresses()
        renderEdges()
        rates.selectItem(at:[50,75,100,125,150,200].firstIndex(of:Int(speed*100)) ?? 2)
        showIcon.state=prefs.bool(forKey:"hidden") ? .off:.on
        bar.isVisible=showIcon.state == .on
        refreshIcon()
    }
    func refreshIcon(){
        if let image=NSImage(systemSymbolName:remote ? "cursorarrow.rays":"computermouse",accessibilityDescription:"云飞键鼠"){
            if online {
                let green=NSImage(size:image.size)
                green.lockFocus()
                let rect=NSRect(origin:.zero,size:image.size)
                image.draw(in:rect)
                NSColor.systemGreen.setFill()
                rect.fill(using:.sourceIn)
                green.unlockFocus()
                green.isTemplate=false
                bar.button?.image=green
            }else{
                image.isTemplate=true
                bar.button?.image=image
            }
        }
        bar.button?.toolTip=status
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{settings();return true}
    @objc func copyIP(){NSPasteboard.general.clearContents();NSPasteboard.general.setString(addresses(),forType:.string)}
    @objc func toggleIcon(){prefs.set(showIcon.state == .off,forKey:"hidden");refresh()}
    @objc func changeSpeed(){speed=Double([50,75,100,125,150,200][rates.indexOfSelectedItem])/100;prefs.set(speed,forKey:"speed")}
    @objc func direct(){
        let ip=address.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard IPv4Address(ip) != nil else{status="请粘贴单个 IPv4 地址";refresh();return}
        start("host",ip)
    }
}
