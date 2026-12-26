import AppKit

// WindowServer applies cursor association and hiding to the foreground app.
final class CaptureWindow:NSWindow {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
}
final class CursorShield {
    let window=CaptureWindow(contentRect:NSRect(x:0,y:0,width:16,height:16),styleMask:.borderless,backing:.buffered,defer:false)
    var previous:NSRunningApplication?
    init(){
        window.isReleasedWhenClosed=false
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        window.level = .floating
        window.hasShadow=false;window.isOpaque=false
        window.backgroundColor = .clear
        window.isExcludedFromWindowsMenu=true
    }
    func show(at point:CGPoint) {
        let height=CGDisplayBounds(CGMainDisplayID()).height
        window.setFrameOrigin(CGPoint(x:point.x-8,y:height-point.y-8))
        previous=NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
    }
    func close(){
        let restore=NSApp.isActive
        window.orderOut(nil)
        if restore,let previous,previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous.activate(options:[])
        }
        previous=nil
    }
    var focused:Bool { NSApp.isActive && window.isKeyWindow }
    func cursorAbsent()->Bool {
        guard let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]], !rows.isEmpty else{return false}
        let level=Int(CGWindowLevelForKey(.cursorWindow))
        return !rows.contains {($0["kCGWindowLayer"] as? Int)==level && ($0["kCGWindowAlpha"] as? Double ?? 1)>0}
    }
}
extension Tool {
    // Re-arm only inside a display. A menu dismissal or stale movement
    // at the edge cannot export control on a newly established connection.
    func rearm(){
        armed=false;ignoreUntil=now()+0.25
        if !receiver,let p=CGEvent(source:nil)?.location {armIfInside(p)}
    }
    func armIfInside(_ p:CGPoint){
        armed=bounds.contains{p.y >= $0.minY && p.y < $0.maxY && p.x >= $0.minX+12 && p.x < $0.maxX-12}
    }
    func beginCapture(_ b:CGRect,_ p:CGPoint){
        parked=CGPoint(x:right ? b.maxX-2:b.minX+2,y:clamp(floor(p.y),b.minY+26,b.maxY-26))
        preparing=true;bufferedDelta = .zero;corrections=0
        let n=turn.id
        DispatchQueue.main.async { [weak self,weak activeLink=link] in
            guard let self,let activeLink,self.link===activeLink,self.preparing,self.turn.id==n else{return}
            self.shield.show(at:self.parked)
            let deadline=now()+0.45
            let timer=Timer(timeInterval:0.008,repeats:true){[weak self] timer in
                guard let self,self.remote,!self.receiver else{timer.invalidate();return}
                if !self.preparing {self.checkPointer();return}
                if now()>deadline {
                    controlLog.error("capture failed: foreground=\(self.shield.focused) hidden=\(self.hiddenByUs)")
                    self.leave();return
                }
                guard self.shield.focused else{return}
                if !self.hiddenByUs {
                    guard CGAssociateMouseAndMouseCursorPosition(0) == .success,
                          CGWarpMouseCursorPosition(self.parked) == .success,self.hidePointer() else{self.leave();return}
                }
                guard self.shield.cursorAbsent() else{return}
                self.preparing=false
                self.safeAt=now()
                self.nextVisibilityCheck=now()+0.1
                controlLog.notice("foreground confirmed; cursor layer absent")
                self.startTransfer(b,p)
            }
            self.cursorTimer=timer
            RunLoop.main.add(timer,forMode:.common)
        }
    }
    func locked()->Bool{
        guard !preparing,hiddenByUs,shield.focused,let p=CGEvent(source:nil)?.location else{return false}
        return abs(p.x-parked.x)<=1 && abs(p.y-parked.y)<=1
    }
    func checkPointer(){
        guard remote,!receiver,!preparing else{return}
        if !shield.focused || (now()>=nextVisibilityCheck && !shield.cursorAbsent()){
            controlLog.error("focus or visibility changed; release")
            releaseControl();return
        }
        if now()>=nextVisibilityCheck {nextVisibilityCheck=now()+0.1}
        guard !locked() else{return}
        corrections+=1
        if corrections==1 {controlLog.notice("local cursor drift detected; reasserting lock")}
        safeAt=now()+0.10
        if corrections>4 || !hiddenByUs || !shield.window.isVisible ||
            CGAssociateMouseAndMouseCursorPosition(0) != .success ||
            CGWarpMouseCursorPosition(parked) != .success {
            controlLog.error("lost pointer lock; returning to host")
            releaseControl()
        }
    }
    func allowPress(_ e:CGEvent)->Bool {
        guard !turn.pending,now()>=safeAt,locked(),shield.cursorAbsent() else{
            blockedButton=e.getIntegerValueField(.mouseEventButtonNumber)
            controlLog.error("unsafe click blocked; returning to host")
            releaseControl()
            return false
        }
        return true
    }
    func unlock(){
        cursorTimer?.invalidate();cursorTimer=nil
        CGAssociateMouseAndMouseCursorPosition(1)
        preparing=false
        CGWarpMouseCursorPosition(anchor)
        revealPointer()
        shield.close()
        controlLog.notice("lock corrections=\(self.corrections)")
    }
    func configureMotion(_ l:Link){
        channel=MotionChannel()
        guard receiver else{return}
        channel.sendOffer={ [weak l] d in l?.send(d) }
        channel.accepted={ [weak self,weak l] d in
            guard let self,let l,self.link===l,self.online,self.remote else{return}
            self.receiveControl(d)
            if now()-self.channel.lastAck>0.4 {
                self.channel.lastAck=now();l.send(Data([13]))
            }
        }
        channel.listen()
    }
    func moveRemote(_ dx:Double,_ dy:Double){
        guard channel.negotiated else{link?.send(turn.wrap(frame(2,dx,dy)));return}
        let d=turn.wrap(motion.add(dx,dy))
        pendingMove=d
        if !channel.send(d) || now()-channel.lastAck>1 || now()-lastCheckpoint>=0.012 {flushMotion()}
        else if checkpoint==nil {
            let item=DispatchWorkItem{[weak self] in self?.flushMotion()}
            checkpoint=item
            DispatchQueue.main.asyncAfter(deadline:.now()+0.012,execute:item)
        }
    }
    func flushMotion(){
        checkpoint?.cancel();checkpoint=nil
        if let d=pendingMove {link?.send(d);lastCheckpoint=now();pendingMove=nil}
    }
    func resetMotion(){
        checkpoint?.cancel();checkpoint=nil;pendingMove=nil
        motion=Motion();lastCheckpoint=0
    }
}
