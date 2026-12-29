import AppKit

// WindowServer applies cursor association and hiding to the foreground app.
final class CaptureWindow:NSWindow {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
}
final class CursorShield {
    let surface=NSView(frame:NSRect(x:0,y:0,width:16,height:16))
    var renewAt=0.0
    var extraHide=false
    var parkOrigin=CGPoint.zero,parkAlternate=CGPoint.zero
    let window=CaptureWindow(contentRect:NSRect(x:0,y:0,width:16,height:16),styleMask:.borderless,backing:.buffered,defer:false)
    var previous:NSRunningApplication?
    init(){
        window.isReleasedWhenClosed=false
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        window.level = .floating
        window.hasShadow=false;window.isOpaque=false
        window.contentView=surface
        window.backgroundColor = NSColor.clear
        window.isExcludedFromWindowsMenu=true
    }
    func place(_ point:CGPoint) {
        let height=CGDisplayBounds(CGMainDisplayID()).height
        let origin=CGPoint(x:point.x-8,y:height-point.y-8)
        if window.frame.origin != origin {window.setFrameOrigin(origin)}
    }
    func show(at point:CGPoint) {
        place(point)
        previous=NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
        renewAt=now()+0.48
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
}
// AppKit and the handoff state stay on the main thread. A slow enumeration
// can never queue a second periodic scan, or complete into another turn.
final class VisibilityProbe {
    private let queue=DispatchQueue(label:"studio.yunfei.cursor",qos:.userInitiated)
    private var running=false
    func request(at point:CGPoint,_ done:@escaping (Bool,Double)->Void) {
        guard !running else{return}
        running=true
        queue.async {
            let start=now()
            let hidden=Self.cursorAbsent(at:point)
            let cost=now()-start
            DispatchQueue.main.async {
                self.running=false
                done(hidden,cost)
            }
        }
    }
    static func cursorAbsent(at point:CGPoint)->Bool {
        guard let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]], !rows.isEmpty else{return false}
        let level=Int(CGWindowLevelForKey(.cursorWindow))
        // WindowServer also puts fixed menu-bar overlays on the cursor layer.
        // A cursor image must cover its hotspot. Include rounding and the 1pt nudge.
        for row in rows where (row["kCGWindowLayer"] as? Int)==level && (row["kCGWindowAlpha"] as? Double ?? 1)>0 {
            guard let raw=row["kCGWindowBounds"] as? [String:Any],
                  let bounds=CGRect(dictionaryRepresentation:raw as CFDictionary),
                  !bounds.isEmpty else{return false}
            if bounds.insetBy(dx:-4,dy:-4).contains(point) {return false}
        }
        return true
    }
}
// Reading the global position can block inside WindowServer. Keep one
// request outstanding, on a different queue from window-list enumeration.
final class PositionProbe {
    private let queue=DispatchQueue(label:"studio.yunfei.position",qos:.userInteractive)
    private var running=false
    func request(_ done:@escaping (CGPoint?,Double)->Void){
        guard !running else{return}
        running=true
        queue.async {
            let start=now()
            let p=CGEvent(source:nil)?.location
            let cost=now()-start
            DispatchQueue.main.async {
                self.running=false
                done(p,cost)
            }
        }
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
        armed=screens.contains{route.direction.armedInside($0.box,p)}
    }
    func beginCapture(_ b:CGRect,_ p:CGPoint){
        parked=side.hostLock(b,p)
        shield.parkAlternate=side.hostLock(b,p,nudge:true)
        recoveryUntil=0;rehid=false
        shield.parkOrigin=parked
        preparing=true;corrections=0
        let n=turn.id
        // The event tap already runs on the main run loop: showing the shield
        // here skips a run-loop hop before the window can take focus.
        // Only after a real edge hit and accepted hide request. The pad can acknowledge
        // while AppKit activates. No input is forwarded until both are ready.
        if hiddenByUs {startTransfer(b,p)}
        shield.show(at:parked)
        let deadline=now()+0.45
        var lockedOnce=false
        var nextNudge=now()+0.04
        let timer=Timer(timeInterval:0.008,repeats:true){[weak self,weak activeLink=link] timer in
            guard let self,self.remote,!self.receiver else{timer.invalidate();return}
            if !self.preparing {self.timing.tick(now());self.checkPointer();return}
            guard let activeLink,self.link===activeLink,self.turn.id==n else{timer.invalidate();return}
            if now()>deadline {
                controlLog.error("capture failed: foreground=\(self.shield.focused) hidden=\(self.hiddenByUs)")
                self.releaseControl();return
            }
            guard self.shield.focused else{return}
            if !lockedOnce {
                lockedOnce=true
                self.warpedLockAt=now()
                guard self.hidePointer(force:true),
                      CGAssociateMouseAndMouseCursorPosition(0) == .success,
                      CGWarpMouseCursorPosition(self.parked) == .success else{self.releaseControl();return}
                // WindowServer can drop the hide while the shield window becomes
                // key or when association is switched off; re-assert the hide
                // right after the warp so the pointer never lingers at the park point.
                if self.hidePointer(force:true) {
                    _ = CGAssociateMouseAndMouseCursorPosition(0)
                }
            }
            // Complete the handoff as soon as the warp has committed instead of
            // waiting for a window-server probe. The first regular probe
            // (55 ms later) and every button press still verify the hidden
            // cursor layer, and a transient layer freezes forwarding again.
            if let loc=CGEvent(source:nil)?.location,
               abs(loc.x-self.parked.x)<=1 && abs(loc.y-self.parked.y)<=1 {
                self.preparing=false
                self.safeAt=now()
                self.lastPositionCheck=now()
                self.nextVisibilityCheck=now()+0.055
                controlLog.notice("foreground confirmed; cursor locked")
                if self.ackDeadline==0 {self.startTransfer(b,p)}
                if let reply=self.earlyReply {
                    self.earlyReply=nil
                    self.confirmTransfer(reply)
                }
                DispatchQueue.main.async { [weak self] in self?.refreshIcon() }
                // AppKit finishes the activation hand-off asynchronously and
                // WindowServer may show the pointer again right then; hide once
                // more after it settles so nothing is drawn at the park point.
                DispatchQueue.main.asyncAfter(deadline:.now()+0.030){[weak self] in
                    guard let self,self.remote,self.turn.id==n,self.hiddenByUs,!self.preparing else{return}
                    if cursorIsVisible() != 0 {
                        _ = self.hidePointer(force:true)
                        _ = CGAssociateMouseAndMouseCursorPosition(0)
                    }
                }
                return
            }
            if now()>=nextNudge {
                nextNudge=now()+0.06
                self.parked = self.parked == self.shield.parkOrigin ? self.shield.parkAlternate : self.shield.parkOrigin
                self.warpedLockAt=now()
                guard CGAssociateMouseAndMouseCursorPosition(0) == .success,
                      CGWarpMouseCursorPosition(self.parked) == .success else{self.releaseControl();return}
            }
        }
        self.cursorTimer=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func locked()->Bool{
        guard !preparing,hiddenByUs,shield.focused,let p=CGEvent(source:nil)?.location else{return false}
        return abs(p.x-parked.x)<=1 && abs(p.y-parked.y)<=1
    }
    func lockFresh()->Bool {
        let t=now()
        guard hiddenByUs,recoveryUntil==0 || t<=recoveryUntil else{return false}
        if t<=nextVisibilityCheck+0.25 && t<=lastPositionCheck+0.15 {return true}
        // A late callback is not evidence that the cursor moved. Revalidate
        // synchronously once, before accepting any more input. Fail closed.
        let deadline=lastPositionCheck+0.45
        // After a delayed run-loop callback, reacquire once while input is
        // still gated. Never replay a click or trust a stale position sample.
        if recoveryUntil==0,t<=deadline,t<=nextVisibilityCheck+0.45,shield.focused,
           (!locked() || cursorIsVisible() != 0 || !VisibilityProbe.cursorAbsent(at:parked)) {
            correctDrift()
            guard remote,hiddenByUs,shield.focused,now()<deadline else{return false}
            // WindowServer commits the warp asynchronously. Hold input until a
            // new layer sample and a synchronous position check both succeed.
            lastPositionCheck=now()
            recoveryUntil=min(deadline,lastPositionCheck+0.10)
            nextVisibilityCheck=lastPositionCheck
            rehid=false
            controlLog.notice("late lock awaiting independent verification")
            return true
        }
        guard recoveryUntil==0,t<=deadline,t<=nextVisibilityCheck+0.45,
              locked(),cursorIsVisible()==0,VisibilityProbe.cursorAbsent(at:parked),
              locked(),cursorIsVisible()==0,now()<=deadline,now()-t<=0.10 else{
            controlLog.error("late check failed ageMs=\(Int((t-self.lastPositionCheck)*1000)) recovery=\(self.recoveryUntil>0)")
            return false
        }
        let age=Int((t-lastPositionCheck)*1000)
        lockRevision &+= 1
        lastPositionCheck=now()
        nextVisibilityCheck=lastPositionCheck+0.055
        controlLog.notice("late lock revalidated ageMs=\(age)")
        return true
    }
    func checkPointer(){
        guard remote,!receiver,!preparing else{return}
        guard shield.focused,lockFresh() else{
            controlLog.error("focus changed or pointer check overdue; release")
            releaseControl();return
        }
        // Cheap self-heal: if the cursor ever reports visible again (a hide
        // dropped during activation or a focus change), hide it right here
        // instead of waiting for the next window-list probe.
        if cursorIsVisible() != 0 {
            _ = hidePointer(force:true)
            _ = CGAssociateMouseAndMouseCursorPosition(0)
        }
        // Refresh the parked cursor before WindowServer recreates its layer.
        // Move along the edge, never toward the centre, and keep real deltas.
        if now()>=shield.renewAt && recoveryUntil==0 && !turn.pending {
            shield.renewAt=now()+0.48
            let target=parked == shield.parkOrigin ? shield.parkAlternate:shield.parkOrigin
            guard CGAssociateMouseAndMouseCursorPosition(0) == .success,
                  CGWarpMouseCursorPosition(target) == .success else{releaseControl();return}
            parked=target
            lockRevision &+= 1
        }
        pollPosition()
        if now()>=nextVisibilityCheck {
            let n=turn.id,revision=lockRevision
            probe.request(at:parked) { [weak self,weak activeLink=link] hidden,cost in
                guard let self,let activeLink,self.link===activeLink,self.remote,
                      self.turn.id==n,!self.preparing,self.lockRevision==revision else{return}
                self.timing.probe.add(cost)
                if hidden != self.lastProbeHidden {
                    self.lastProbeHidden=hidden
                    controlLog.notice("probe hidden=\(hidden,privacy:.public)")
                }
                guard self.shield.focused,self.lockFresh() else{
                    controlLog.error("focus lost or probe overdue")
                    self.releaseControl();return
                }
                guard self.lockRevision==revision else{return}
                if !hidden {
                    self.recoverVisibility()
                    return
                }
                if self.recoveryUntil>0 {
                    guard self.locked() else{
                        self.nextVisibilityCheck=now()
                        return
                    }
                    self.recoveryUntil=0
                    if !self.turn.pending {
                        for input in self.waitingInput.take(){self.forward(input)}
                    }
                    controlLog.notice("cursor hidden again; resumed")
                }
                self.nextVisibilityCheck=now()+0.1
            }
        }
    }
    // A single WindowServer sample can catch a transient cursor layer.
    // Freeze forwarding until a new sample confirms hiding and position.
    func recoverVisibility(){
        if recoveryUntil==0 {
            recoveryUntil=now()+0.10;rehid=false
            controlLog.notice("cursor layer detected; verifying")
        }
        if !rehid {
            rehid=true
            if CGDisplayHideCursor(hiddenDisplay) == .success {hideDepth+=1;shield.extraHide=true}
            _ = CGAssociateMouseAndMouseCursorPosition(1)
            parked = parked == shield.parkOrigin ? shield.parkAlternate : shield.parkOrigin
            warpedLockAt=now()
            guard CGAssociateMouseAndMouseCursorPosition(0) == .success,
                  CGWarpMouseCursorPosition(parked) == .success else{
                releaseControl();return
            }
        }
        nextVisibilityCheck=now()
    }
    func pollPosition(){
        guard now()-lastPositionCheck>=0.005 else{return}
        let n=turn.id,revision=lockRevision
        positionProbe.request { [weak self,weak activeLink=link] p,cost in
            guard let self,let activeLink,self.link===activeLink,self.remote,!self.preparing,
                  self.turn.id==n,self.lockRevision==revision else{return}
            self.timing.position.add(cost)
            guard let p else{
                controlLog.error("position probe unavailable; returning to host")
                self.releaseControl();return
            }
            guard self.shield.focused else{
                controlLog.error("focus lost during position probe; returning to host")
                self.releaseControl();return
            }
            guard self.lockFresh() else{
                controlLog.error("position probe deadline expired; returning to host")
                self.releaseControl();return
            }
            guard self.lockRevision==revision else{return}
            self.lastPositionCheck=now()
            if (abs(p.x-self.parked.x)>1 || abs(p.y-self.parked.y)>1) && !self.locked() {
                self.correctDrift()
            }
        }
    }
    func correctDrift(){
        lockRevision &+= 1
        if now()-lastCorrection>0.5 {corrections=0}
        lastCorrection=now()
        corrections+=1
        if corrections==1 {controlLog.notice("local cursor drift detected; reasserting lock")}
        safeAt=now()+0.10
        guard corrections<=4,hiddenByUs,shield.window.isVisible else{
            controlLog.error("lost pointer lock; returning to host")
            releaseControl()
            return
        }
        if CGDisplayHideCursor(hiddenDisplay) == .success {hideDepth+=1;shield.extraHide=true}
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        guard CGAssociateMouseAndMouseCursorPosition(0) == .success else{
            controlLog.error("lost pointer lock; returning to host")
            releaseControl()
            return
        }
        warpedLockAt=now()
        if CGWarpMouseCursorPosition(parked) != .success {
            controlLog.error("could not reassert pointer lock; returning to host")
            releaseControl()
        }
    }
    func allowPress(_ e:CGEvent)->Bool {
        // Never authorize a button-down from a cached asynchronous observation.
        let start=now()
        defer {timing.press.add(now()-start)}
        guard recoveryUntil==0,!turn.pending,now()>=safeAt,lockFresh(),locked(),VisibilityProbe.cursorAbsent(at:parked),locked(),lockFresh(),now()>=safeAt else{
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
        recoveryUntil=0;preparing=false;lockRevision &+= 1;warpedLockAt = -10.0;keepAliveWarpAt = -10.0
        CGWarpMouseCursorPosition(anchor)
        shield.extraHide=false
        revealPointer()
        shield.close()
        controlLog.notice("lock corrections=\(self.corrections)")
    }
    func configureMotion(_ l:Link){
        channel=MotionChannel()
        guard receiver else{return}
        channel.sendOffer={ [weak l] d in l?.send(d) }
        channel.accepted={ [weak self,weak l] batch in
            guard let self,let l,self.link===l,self.online,self.remote else{return}
            self.acceptMotion(batch)
            if now()-self.channel.lastAck>0.4 {
                self.channel.lastAck=now();l.send(Data([13]))
            }
        }
        channel.listen()
    }
    func moveRemote(_ dx:Double,_ dy:Double){
        let start=now()
        defer {timing.send.add(now()-start)}
        guard channel.negotiated || motion.trace != nil else{link?.send(turn.wrap(frame(2,dx,dy)));return}
        // Every mouse event goes out as its own datagram: the pad now has a
        // local 6 ms renderer, so batching here only adds latency.
        let d=turn.wrap(motion.add(dx,dy))
        if channel.send(d) {
            lastMotionSent=now();repair.sent(d,at:lastMotionSent)
            if lastMotionSent-channel.lastAck>0.65 && lastMotionSent-lastCheckpoint>0.025 {
                pendingMove=d;flushMotion()
            }
        }
        else {pendingMove=d;flushMotion()}
    }
    func flushMotion(){
        checkpoint?.cancel();checkpoint=nil
        if let d=pendingMove {link?.send(d);lastCheckpoint=now();pendingMove=nil}
    }
    func resetMotion(){
        checkpoint?.cancel();checkpoint=nil;pendingMove=nil
        repair.sent(nil,at:now())
        earlyReply=nil;waitingInput=TransferBuffer();ackDeadline=0
        motion=Motion();lastCheckpoint=0
        lastArrival=0;vel = .zero;shown=pos
    }
    // MARK: host keepalive
    // The pad only knows motion stopped if it keeps hearing from the host.
    // While remote and idle, send a zero-delta cumulative frame every ~20 ms.
    func startHostKeepAlive(){
        stopHostKeepAlive()
        lastMotionSent=now()
        let timer=Timer(timeInterval:0.006,repeats:true){[weak self] _ in self?.hostKeepTick()}
        keepAliveTimer=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func stopHostKeepAlive(){
        keepAliveTimer?.invalidate();keepAliveTimer=nil
    }
    func hostKeepTick(){
        guard !receiver,remote,!turn.pending,recoveryUntil==0 else{return}
        let t=now(),idle=now()-lastMotionSent
        if let copy=repair.take(at:t,idle:idle) {_ = channel.send(copy)}
        guard idle>=0.020 else{return}
        guard channel.negotiated else{return}
        let snapshot=turn.wrap(motion.add(0,0))
        let sent=channel.send(snapshot)
        lastMotionSent=t
        if (!sent || t-channel.lastAck>0.65) && t-lastCheckpoint>0.1 {
            pendingMove=snapshot;flushMotion()
        }
    }
    // MARK: pad renderer
    // Decouple drawing from network arrival: a steady 6 ms timer moves the
    // cursor toward the authoritative position, and extrapolates along the
    // recent velocity when datagrams stop arriving (Wi-Fi burst loss).
    func startRenderer(){
        stopRenderer()
        let t=now()
        shown=pos;lastArrival=t;renderLast=t
        vel = .zero;velBasePos=pos;velBaseTime=t
        let timer=Timer(timeInterval:0.006,repeats:true){[weak self] _ in self?.renderTick()}
        renderTimer=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func stopRenderer(){
        renderTimer?.invalidate();renderTimer=nil;vel = .zero
    }
    func noteVelocity(_ t:Double){
        let dt=t-velBaseTime
        guard dt>=0.004 else{return}
        let vx=clamp((pos.x-velBasePos.x)/dt,-9000,9000),vy=clamp((pos.y-velBasePos.y)/dt,-9000,9000)
        vel=CGPoint(x:vel.x*0.3+vx*0.7,y:vel.y*0.3+vy*0.7)
        velBasePos=pos;velBaseTime=t
    }
    func renderTick(){
        guard receiver,remote,turn.active else{return}
        let t=now()
        let dt=t-renderLast
        guard dt>=0.002 else{return}
        renderLast=t
        var next=shown
        if t-lastArrival>0.022 {
            let step=CGPoint(x:vel.x*dt,y:vel.y*dt)
            next.x=clamp(shown.x+step.x,area.minX,area.maxX-1)
            next.y=clamp(shown.y+step.y,area.minY,area.maxY-1)
            let decay=pow(0.93,min(dt,0.03)*125)
            vel=CGPoint(x:vel.x*decay,y:vel.y*decay)
            if abs(vel.x)+abs(vel.y)<10 {vel = .zero}
        } else {
            let ex=pos.x-shown.x,ey=pos.y-shown.y
            let err=abs(ex)+abs(ey)
            if err>240 {
                next=pos
            } else {
                let spd=max(abs(vel.x)+abs(vel.y),900)
                let tau=clamp(err/(1.6*spd),0.006,0.05)
                let k=1-exp(-dt/tau)
                next.x=clamp(shown.x+ex*k,area.minX,area.maxX-1)
                next.y=clamp(shown.y+ey*k,area.minY,area.maxY-1)
            }
        }
        let dx=next.x-shown.x,dy=next.y-shown.y
        guard abs(dx)+abs(dy)>=0.02 else{return}
        shown=next
        postAt(shown,CGPoint(x:dx,y:dy))
    }
}