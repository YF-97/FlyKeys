import AppKit
import Network

let port:NWEndpoint.Port=48576
func now()->Double {ProcessInfo.processInfo.systemUptime}
func clamp(_ x:Double,_ a:Double,_ b:Double)->Double {min(b,max(a,x))}
func frame(_ kind:UInt8,_ x:Double,_ y:Double)->Data {
    let pair=[x,y]
    return Data([kind])+pair.withUnsafeBytes{Data($0)}
}
func coords(_ d:Data)->CGPoint {
    d.withUnsafeBytes{CGPoint(x:$0.loadUnaligned(fromByteOffset:1,as:Double.self),y:$0.loadUnaligned(fromByteOffset:9,as:Double.self))}
}
func addresses()->String {
    var head:UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&head)==0 else{return "无网络"}
    defer {freeifaddrs(head)}
    var ips=[String]()
    var p=head
    while let i=p?.pointee {
        p=i.ifa_next
        guard let a=i.ifa_addr, a.pointee.sa_family==AF_INET, i.ifa_flags & UInt32(IFF_LOOPBACK)==0 else {continue}
        var buf=[CChar](repeating:0,count:64)
        if getnameinfo(a,socklen_t(a.pointee.sa_len),&buf,64,nil,0,NI_NUMERICHOST)==0 {ips.append(String(cString:buf))}
    }
    return ips.joined(separator:" / ")
}
let moves:[CGEventType]=[.mouseMoved,.leftMouseDragged,.rightMouseDragged,.otherMouseDragged]
let downs:[CGEventType]=[.leftMouseDown,.rightMouseDown,.otherMouseDown]
let ups:[CGEventType]=[.leftMouseUp,.rightMouseUp,.otherMouseUp]
let types=moves+downs+ups+[.scrollWheel,.keyDown,.keyUp,.flagsChanged]
final class Tool:NSObject,NSApplicationDelegate {
    let bar=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    var listener:NWListener?, link:Link?, tap:CFMachPort?
    var side=Side.right, speed=1.0
    var supportsVertical=false,supportsTrace=false
    var screens=[Monitor](),portals=[Portal](),route=Route(),layoutKey=""
    var edgesEnabled=true, protectCorners=true, hintEnabled=false, localTakeover=true
    var hintWindows=[NSWindow]()
    var withheldButtons=Set<Int64>(),withheldEscape=false
    lazy var edgeUI=EdgeSettings()
    var timing=TurnTiming()
    let probe=VisibilityProbe()
    var pings=[Double]()
    var repair=TailRepair(),warmAfter=0.0
    func prewarm(_ p:CGPoint,_ dx:Double,_ dy:Double){
        guard armed,now()>warmAfter,pings.isEmpty,let link,
              let portal=portals.first(where:{
                  $0.stripe(80).contains(p) && ($0.side.vertical ? dy:dx)*$0.side.sign>0 &&
                  abs($0.side.edge($0.display.box)-$0.side.axis(p))>3
              }) else{return}
        warmAfter=now()+0.65
        pings.append(now());link.send(Data([5]))
        // No focus, cursor or control change before crossing.
        shield.place(portal.side.hostLock(portal.display.box,p))
    }
    var turn=Handoff(),hideDepth=0,hiddenDisplay:CGDirectDisplayID=CGMainDisplayID(),compatible=false,paused=true
    var hiddenByUs:Bool {hideDepth>0}
    var remote:Bool {turn.active}
    var recoveryUntil=0.0,rehid=false,warpedLockAt = -10.0,keepAliveWarpAt = -10.0
    var lastCorrection=0.0
    var firstReadyAt=0.0,settledTicks=0,previousTick=0.0
    var sleeping=false,entryTravel=0.0
    var earlyReply:Data?
    var preparing=false,waitingInput=TransferBuffer(),ackDeadline=0.0,nextVisibilityCheck=0.0,lastProbeHidden=true
    let positionProbe=PositionProbe()
    var lastPositionCheck=0.0,lockRevision:UInt64=0
    lazy var shield=CursorShield()
    var safeAt=0.0,blockedButton:Int64?
    var channel=MotionChannel(),motion=Motion(),pendingMove:Data?,checkpoint:DispatchWorkItem?
    var lastCheckpoint=0.0,armed=false,parked=CGPoint.zero,cursorTimer:Timer?,corrections=0
    var renderTimer:Timer?,keepAliveTimer:Timer?,lastMotionSent=0.0
    var shown=CGPoint.zero,lastArrival=0.0,renderLast=0.0
    var vel=CGPoint.zero,velBasePos=CGPoint.zero,velBaseTime=0.0
    var tapSource:CFRunLoopSource?
    var lastToggle = -10.0
    var anchor=CGPoint.zero, pos=CGPoint.zero, area=CGRect.zero
    var status="未连接", rtt="—"
    var held=[Int:CGEvent](), buttons=[Int:CGEvent]()
    var role="",manualIP="",secret:String?,candidate:Data?,exchange:Exchange?,prompt:NSAlert?
    var browser:NWBrowser?,endpoints=[NWEndpoint](),attempt=0,retry=0.0
    var localOK=false,otherOK=false
    var receiver:Bool {role=="pad"}
    var online:Bool {!paused && compatible && secret != nil && link?.ready==true}
    var panel:NSWindow?
    let connectionButton=ConnectionButton()
    let stateItem=NSMenuItem(), connectionItem=NSMenuItem()
    var connectionTitle:String {role.isEmpty ? "立即连接":"停止连接"}
    let summary=NSTextField(labelWithString:""),ipLabel=NSTextField(labelWithString:""),address=NSTextField()
    let rates=NSPopUpButton()
    let showIcon=NSButton(checkboxWithTitle:"在菜单栏显示小图标",target:nil,action:nil)
    var ignoreUntil=0.0
    func applicationDidFinishLaunching(_ notification:Notification){
        editMenu()
        setupStatusMenu()
        _ = enableBackgroundCursor()
        setSuppressionInterval(0.0001)
        if let mode=prefs.string(forKey:"role"){prefs.set(mode,forKey:"lastRole")}
        else if prefs.string(forKey:"lastRole")==nil && readSecret() != nil && prefs.string(forKey:"ip") != nil {
            prefs.set("host",forKey:"lastRole")
        }
        prefs.register(defaults:["edgesEnabled":true,"protectCorners":true,"localTakeover":true])
        edgesEnabled=prefs.bool(forKey:"edgesEnabled")
        protectCorners=prefs.bool(forKey:"protectCorners")
        hintEnabled=prefs.bool(forKey:"edgeHint")
        localTakeover=prefs.bool(forKey:"localTakeover")
        speed=prefs.object(forKey:"speed") as? Double ?? 1
        screensChanged()
        refresh()
        if let mode=prefs.string(forKey:"role"){start(mode,prefs.string(forKey:"direct") ?? "")}else{settings()}
        let timer=Timer(timeInterval:0.5,repeats:true){[weak self] _ in self?.tick()}
        RunLoop.main.add(timer,forMode:.common)
        NotificationCenter.default.addObserver(self,selector:#selector(screensChanged),name:NSApplication.didChangeScreenParametersNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(resumeWake),name:NSWorkspace.didWakeNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(resetSleep),name:NSWorkspace.willSleepNotification,object:nil)
    }
    @objc func screensChanged(){
        loadDisplays()
    }
    @objc func resetSleep(){sleeping=true;resetNetwork()}
    @objc func resumeWake(){
        sleeping=false
        firstReadyAt=0
        loadDisplays()
        guard !paused else{return}
        retry=now()+0.5
        controlLog.notice("wake: rebuilding paired session")
    }
    func applicationWillTerminate(_ notification:Notification){shutdown()}
    @objc func quit(){NSApp.terminate(nil)}
    func access(_ host:Bool)->Bool{
        if !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt":true] as CFDictionary){
            status="请授权辅助功能后重开";refresh();return false
        }
        if host && !CGPreflightListenEventAccess(){_ = CGRequestListenEventAccess();status="请授权输入监控后重开";refresh();return false}
        return true
    }
    func install()->Bool{
        removeTap()
        let mask=types.reduce(UInt64(0)){$0 | (UInt64(1)<<$1.rawValue)}
        guard let t=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:{ _,kind,event,ptr in
            let owner=Unmanaged<Tool>.fromOpaque(ptr!).takeUnretainedValue()
            if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
                owner.releaseControl();if let t=owner.tap{CGEvent.tapEnable(tap:t,enable:true)};return Unmanaged.passUnretained(event)
            }
            if owner.receiver {return owner.localPadEvent(event) ? nil : Unmanaged.passUnretained(event)}
            return owner.capture(event) ? nil : Unmanaged.passUnretained(event)
        },userInfo:Unmanaged.passUnretained(self).toOpaque()) else{return false}
        tap=t
        tapSource=CFMachPortCreateRunLoopSource(nil,t,0)
        CFRunLoopAddSource(CFRunLoopGetMain(),tapSource,.commonModes)
        CGEvent.tapEnable(tap:t,enable:true)
        return true
    }
    func removeTap(){
        if let tap {CGEvent.tapEnable(tap:tap,enable:false)}
        if let tapSource {CFRunLoopRemoveSource(CFRunLoopGetMain(),tapSource,.commonModes);CFRunLoopSourceInvalidate(tapSource)}
        if let tap {CFMachPortInvalidate(tap)}
        tapSource=nil;tap=nil
    }
    func capture(_ e:CGEvent)->Bool{
        let t=e.type
        let dx=e.getDoubleValueField(.mouseEventDeltaX)
        let dy=e.getDoubleValueField(.mouseEventDeltaY)
        // Parking the cursor moves it by hundreds of points. WindowServer can
        // report that warp as a mouse move with a large negative delta, and
        // may deliver it tens of milliseconds late. Filter by the event's own
        // timestamp, and never queue pre-lock motion while preparing.
        if moves.contains(t) && remote {
            let eventTime = e.timestamp>0 ? Double(e.timestamp)*1e-9 : now()
            if preparing {
                // Only real inward progress before the first cursor warp.
                let step=(side.vertical ? dy:dx)*side.sign*speed
                if warpedLockAt<0,eventTime>=timing.started,step>0,step<=64,entryTravel<96 {
                    let delta=min(step,96-entryTravel)
                    entryTravel+=delta
                    let axis=delta*side.sign
                    if !waitingInput.append(.move(side.vertical ? 0:axis,side.vertical ? axis:0)) {releaseControl()}
                }
                return true
            }
            if eventTime <= warpedLockAt + 0.030 {return true}
            // Only a plain move can be the echo of the 1 px keep-alive warp;
            // a held-button drag must never be filtered, however slow.
            if t == .mouseMoved,eventTime <= keepAliveWarpAt + 0.015 && abs(dx)<=2 && abs(dy)<=2 {return true}
        }
        if let button=blockedButton,e.getIntegerValueField(.mouseEventButtonNumber)==button {
            if ups.contains(t){blockedButton=nil;return true}
            if downs.contains(t){blockedButton=nil}
            if moves.contains(t) && t != .mouseMoved {return true}
        }
        if t == .keyDown && e.flags.contains([.maskControl,.maskAlternate]){
            let key=e.getIntegerValueField(.keyboardEventKeycode)
            if [53,43].contains(key) {
                if e.getIntegerValueField(.keyboardEventAutorepeat)==0 {
                    if remote {releaseControl()}
                    if key==43 {DispatchQueue.main.async{self.settings()}}
                }
                return true
            }
        }
        if !remote {
            guard t == .mouseMoved,online,firstReadyAt<0,canCross else{return false}
            prewarm(e.location,dx,dy)
            updateHints(e.location)
            if !armed {armIfInside(e.location);return false}
            guard now()>ignoreUntil,
                  let portal=portals.first(where:{$0.hit(e.location,dx,dy)}),
                  !CGEventSource.buttonState(.combinedSessionState,button:.left),
                  !CGEventSource.buttonState(.combinedSessionState,button:.right),
                  !CGEventSource.buttonState(.combinedSessionState,button:.center) else{return false}
            side=portal.side
            return enter(portal.display.box,e.location)
        }
        if t == .mouseMoved && e.timestamp>0 {
            timing.input.add(now()-Double(e.timestamp)*1e-9)
        }
        if downs.contains(t) && !allowPress(e){return true}
        if !preparing {
            guard shield.focused else{
                controlLog.error("capture lost foreground; returning to host")
                releaseControl();return true
            }
            guard lockFresh() else{
                controlLog.error("capture lock deadline expired; returning to host")
                releaseControl();return true
            }
        }
        let input:TransferInput
        if moves.contains(t) {
            if !preparing {
                if abs(e.location.x-parked.x)>1 || abs(e.location.y-parked.y)>1 {
                    pollPosition()
                }
                e.location=parked
            }
            input = .move(dx*speed,dy*speed)
        } else {
            guard types.contains(t),let bytes=e.data else{releaseControl();return true}
            input = .event(bytes as Data)
        }
        if turn.pending || preparing || recoveryUntil>0 {
            if !waitingInput.append(input) {releaseControl()}
        } else {
            forward(input)
        }
        return true
    }
    func forward(_ input:TransferInput){
        switch input {
        case let .move(dx,dy):moveRemote(dx,dy)
        case let .event(bytes):
            flushMotion()
            repair.sent(nil,at:now())
            motion.advance()
            link?.send(turn.wrap(Data([3])+bytes))
        }
    }
    func confirmTransfer(_ reply:Data) {
        guard turn.pending else{return}
        if preparing {earlyReply=reply;return}
        guard now()<=ackDeadline,locked(),lockFresh() else{
            controlLog.error("ack rejected: expired or local lock invalid")
            releaseControl();return
        }
        if supportsTrace && reply.count==17 {
            let spec=coords(reply)
            guard let trace=ReturnTrace(side:side,position:spec.x,length:spec.y) else{releaseControl();return}
            motion.trace=trace
        } else if reply.count != 1 {releaseControl();return}
        turn.acknowledge()
        timing.confirmed=now()
        if recoveryUntil==0 {for input in waitingInput.take(){forward(input)}}
        startHostKeepAlive()
        controlLog.notice("host acknowledged \(self.turn.id)")
    }
    func enter(_ b:CGRect,_ p:CGPoint)->Bool{
        timing=TurnTiming();timing.started=now()
        hideHints()
        anchor=side.point(b,side.along(p),inset:24)
        _ = hidePointer()
        resetMotion()
        entryTravel=0
        turn.initiate()
        beginCapture(b,p)
        return true
    }
    func startTransfer(_ b:CGRect,_ p:CGPoint){
        let n=turn.id
        controlLog.notice("host requested \(n)")
        link?.send(turn.wrap(frame(1,Double(side.rawValue),(side.along(p)-side.start(b))/side.length(b))))
        ackDeadline=now()+0.8
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8){[weak self, weak activeLink=link] in
            guard let self,let activeLink,self.link===activeLink,self.turn.pending,self.turn.id==n else{return}
            controlLog.error("handoff timeout")
            self.releaseControl()
        }
    }
    func leave(){
        guard remote else{return}
        controlLog.notice("release \(self.turn.id)")
        timing.log(receiver)
        resetMotion();turn.end();ignoreUntil=now()+0.25
        if receiver {
            stopRenderer()
            for (_,e) in held {
                if e.type != .flagsChanged {e.type = .keyUp}
                e.flags=[];post(e)
            }
            for (_,e) in buttons {
                if let i=downs.firstIndex(of:e.type){e.type=ups[i];e.location=pos;e.flags=[];post(e)}
            }
            held.removeAll();buttons.removeAll()
            if online && !hidePointer(){
                CGWarpMouseCursorPosition(CGPoint(x:area.maxX-1,y:area.midY))
            }
        } else {
            stopHostKeepAlive()
            unlock()
        }
        refreshIcon()
    }
    func packet(_ d:Data){
        guard let k=d.first else{return}
        if d==Data([8,3]) && !compatible {
            guard install() else{stop();status="请授权辅助功能和输入监控";refresh();return}
            compatible=true
            link?.send(Data([14,4]))
            link?.send(Data([15,1]))
            rearm()
            if let link {configureMotion(link)}
            if !receiver && firstReadyAt==0 {
                firstReadyAt=now()+3.5
                previousTick=now();settledTicks=0
                _=shield.window
            }
            status=receiver ? "主机已连接":(firstReadyAt>0 ? "已连接 · 正在准备跨屏":"平板已连接")
            if receiver {_=hidePointer()}
            controlLog.notice("connected pad=\(self.receiver)")
            refresh();return
        }
        guard online else{return}
        if d==Data([14,4]) {supportsVertical=true;refresh();return}
        if d==Data([15,1]) {supportsTrace=true;return}
        if !receiver && k==12 {channel.connect(d,link?.c.currentPath?.remoteEndpoint);return}
        if !receiver && k==13 {
            if channel.lastAck<0 {controlLog.notice("motion datagrams confirmed")}
            channel.lastAck=now();return
        }
        if k==5 && receiver {link?.send(Data([6]));return}
        if k==6 && !receiver {
            guard !pings.isEmpty else{return}
            let elapsed=now()-pings.removeFirst()
            repair.observe(elapsed,at:now())
            if remote {timing.heartbeat.add(elapsed)}
            if elapsed>0.04 || UserDefaults.standard.bool(forKey:"traceRTT") {controlLog.notice("heartbeat RTT ms=\(Int(elapsed*1000))")}
            rtt=String(format:"%.1f",elapsed*1000)
            summary.stringValue=status+"   "+rtt+" ms"
            return
        }
        receiveControl(d)
    }
    // Commit authoritative positions as datagrams arrive. The cursor is drawn
    // by a steady local timer (renderTick), never by network arrival times.
    func acceptMotion(_ batch:[Datagram]){
        let started=now()
        for item in batch {
            timing.delivery.add(started-item.arrival)
            guard let (n,d)=Handoff.parse(item.frame),turn.id==n,d.first==11 || supportsTrace,let delta=motion.read(d) else{continue}
            guard applyMotion(delta,crossed:motion.crossed) else{return}
            lastArrival=item.arrival
            noteVelocity(item.arrival)
        }
        timing.inject.add(now()-started)
    }
    func applyMotion(_ v:CGPoint,crossed:Bool=false)->Bool {
        if v.x != 0 || v.y != 0 {timing.received(now())}
        pos.x+=v.x;pos.y+=v.y
        if buttons.isEmpty && held.isEmpty && (crossed || side.returns(pos,area)) {
            releaseControl();return false
        }
        pos.x=clamp(pos.x,area.minX,area.maxX-1)
        pos.y=clamp(pos.y,area.minY,area.maxY-1)
        return true
    }
    func postMove(_ v:CGPoint){postAt(pos,v)}
    func postAt(_ at:CGPoint,_ v:CGPoint){
        let n=buttons.keys.min() ?? 0
        let kind:CGEventType=buttons.isEmpty ? .mouseMoved:(n==0 ? .leftMouseDragged:n==1 ? .rightMouseDragged:.otherMouseDragged)
        if let e=CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:at,mouseButton:CGMouseButton(rawValue:UInt32(clamping:n)) ?? .left){
            e.setDoubleValueField(.mouseEventDeltaX,value:v.x)
            e.setDoubleValueField(.mouseEventDeltaY,value:v.y)
            e.flags=ModifierKeys.flags(held)
            post(e)
        }
    }
    func inject(_ d:Data){
        guard let k=d.first else{return}
        if k==11 || (k==16 && supportsTrace) || (k==2 && d.count==17) {
            guard let v:CGPoint = k==2 ? coords(d):motion.read(d) else{return}
            guard v.x.isFinite,v.y.isFinite else{return}
            let started=now()
            guard applyMotion(v,crossed:k==16 && motion.crossed) else{return}
            shown=pos
            postMove(v)
            timing.inject.add(now()-started)
        } else if k==3,let e=CGEvent(withDataAllocator:nil, data:Data(d.dropFirst()) as CFData),types.contains(e.type),!moves.contains(e.type){
            repair.sent(nil,at:now())
            motion.advance()
            let key=Int(e.getIntegerValueField(.keyboardEventKeycode))
            let button=Int(e.getIntegerValueField(.mouseEventButtonNumber))
            if e.type == .keyDown {held[key]=e}
            if e.type == .keyUp {held[key]=nil}
            if e.type == .flagsChanged {ModifierKeys.update(e,&held)}
            if downs.contains(e.type) || ups.contains(e.type){
                shown=pos
                guard let local=CGEvent(mouseEventSource:nil,mouseType:e.type,mouseCursorPosition:pos,mouseButton:CGMouseButton(rawValue:UInt32(clamping:button)) ?? .left) else{return}
                local.flags=e.flags
                local.setIntegerValueField(.mouseEventClickState,value:e.getIntegerValueField(.mouseEventClickState))
                local.setIntegerValueField(.mouseEventButtonNumber,value:Int64(button))
                buttons[button]=downs.contains(e.type) ? local:nil
                post(local);return
            }
            e.timestamp=DispatchTime.now().uptimeNanoseconds
            e.location=pos;post(e)
        }
    }
}
let app=NSApplication.shared
let tool=Tool()
app.delegate=tool
app.setActivationPolicy(.accessory)
app.run()
