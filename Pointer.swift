import AppKit

// WindowServer applies cursor association and hiding to the foreground app.
final class CaptureWindow:NSWindow {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
}
final class LockView:NSView {
    let blank:NSCursor = {
        let size=NSSize(width:13,height:17)
        let image=NSImage(size:size)
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin:.zero,size:size).fill(using:.copy)
        image.unlockFocus()
        return NSCursor(image:image,hotSpot:NSPoint(x:6,y:8))
    }()
    override func resetCursorRects(){addCursorRect(bounds,cursor:blank)}
}
final class CursorShield {
    let surface=LockView(frame:NSRect(x:0,y:0,width:16,height:16))
    var pushed=false
    var renewAt=0.0
    var extraHide=false
    var parkOrigin=CGPoint.zero
    let window=CaptureWindow(contentRect:NSRect(x:0,y:0,width:16,height:16),styleMask:.borderless,backing:.buffered,defer:false)
    var previous:NSRunningApplication?
    init(){
        window.isReleasedWhenClosed=false
        window.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        window.level = .floating
        window.hasShadow=false;window.isOpaque=false
        window.contentView=surface
        window.backgroundColor = NSColor.black.withAlphaComponent(0.01)
        window.isExcludedFromWindowsMenu=true
    }
    func show(at point:CGPoint) {
        let height=CGDisplayBounds(CGMainDisplayID()).height
        window.setFrameOrigin(CGPoint(x:point.x-8,y:height-point.y-8))
        previous=NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
        surface.blank.push();pushed=true;renewAt=now()+0.25
    }
    func close(){
        let restore=NSApp.isActive
        if pushed {NSCursor.setHiddenUntilMouseMoves(false);NSCursor.pop();pushed=false}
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
    func request(_ done:@escaping (Bool,Double)->Void) {
        guard !running else{return}
        running=true
        queue.async {
            let start=now()
            let hidden=Self.cursorAbsent()
            let cost=now()-start
            DispatchQueue.main.async {
                self.running=false
                done(hidden,cost)
            }
        }
    }
    static func cursorAbsent()->Bool {
        guard let rows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]], !rows.isEmpty else{return false}
        let level=Int(CGWindowLevelForKey(.cursorWindow))
        return !rows.contains {($0["kCGWindowLayer"] as? Int)==level && ($0["kCGWindowAlpha"] as? Double ?? 1)>0}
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
        // Keep the hidden cursor out of Dock, hot corners and menu tracking.
        parked=CGPoint(x:floor(b.midX),y:floor(b.midY))
        recoveryUntil=0;rehid=false
        shield.parkOrigin=parked
        preparing=true;corrections=0
        let n=turn.id
        DispatchQueue.main.async { [weak self,weak activeLink=link] in
            guard let self,let activeLink,self.link===activeLink,self.preparing,self.turn.id==n else{return}
            self.shield.show(at:self.parked)
            let deadline=now()+0.45
            let timer=Timer(timeInterval:0.008,repeats:true){[weak self] timer in
                guard let self,self.remote,!self.receiver else{timer.invalidate();return}
                if !self.preparing {self.timing.tick(now());self.checkPointer();return}
                if now()>deadline {
                    controlLog.error("capture failed: foreground=\(self.shield.focused) hidden=\(self.hiddenByUs)")
                    self.leave();return
                }
                guard self.shield.focused else{return}
                if !self.hiddenByUs {
                    self.warpedLockAt=now()
                    guard CGAssociateMouseAndMouseCursorPosition(0) == .success,
                          CGWarpMouseCursorPosition(self.parked) == .success,self.hidePointer() else{self.leave();return}
                }
                self.shield.surface.blank.set()
                NSCursor.setHiddenUntilMouseMoves(true)
                self.probe.request { [weak self,weak activeLink] hidden,cost in
                    guard let self,let activeLink,self.link===activeLink,self.remote,
                          self.turn.id==n,self.preparing else{return}
                    self.timing.probe.add(cost)
                    guard hidden,self.shield.focused,now()<=deadline else{return}
                    self.preparing=false
                    guard self.locked() else{self.leave();return}
                    self.safeAt=now()
                    self.lastPositionCheck=now()
                    self.nextVisibilityCheck=now()+0.1
                    controlLog.notice("foreground confirmed; cursor layer absent")
                    self.startTransfer(b,p)
                }
            }
            self.cursorTimer=timer
            RunLoop.main.add(timer,forMode:.common)
        }
    }
    func locked()->Bool{
        guard !preparing,hiddenByUs,shield.focused,let p=CGEvent(source:nil)?.location else{return false}
        return abs(p.x-parked.x)<=1 && abs(p.y-parked.y)<=1
    }
    func lockFresh()->Bool {
        let t=now()
        return hiddenByUs && (recoveryUntil==0 || t<=recoveryUntil) && t<=nextVisibilityCheck+0.25 && t<=lastPositionCheck+0.15
    }
    func checkPointer(){
        guard remote,!receiver,!preparing else{return}
        guard shield.focused,lockFresh() else{
            controlLog.error("focus changed or pointer check overdue; release")
            releaseControl();return
        }
        if now()>=shield.renewAt {
            shield.renewAt=now()+0.20
            parked.x = parked.x==shield.parkOrigin.x ? shield.parkOrigin.x+1:shield.parkOrigin.x
            guard CGAssociateMouseAndMouseCursorPosition(0) == .success,
                  CGWarpMouseCursorPosition(parked) == .success else{releaseControl();return}
            shield.surface.blank.set()
            NSCursor.setHiddenUntilMouseMoves(true)
        }
        pollPosition()
        if now()>=nextVisibilityCheck {
            let n=turn.id
            probe.request { [weak self,weak activeLink=link] hidden,cost in
                guard let self,let activeLink,self.link===activeLink,self.remote,
                      self.turn.id==n,!self.preparing else{return}
                self.timing.probe.add(cost)
                guard self.shield.focused,self.lockFresh() else{
                    controlLog.error("focus lost or probe overdue")
                    self.releaseControl();return
                }
                if !hidden {
                    self.recoverVisibility()
                    return
                }
                if self.recoveryUntil>0 {
                    guard self.locked() else{self.releaseControl();return}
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
        } else if !rehid {
            rehid=true
            shield.surface.blank.set()
            NSCursor.setHiddenUntilMouseMoves(true)
            if !shield.extraHide {
                shield.extraHide = CGDisplayHideCursor(CGMainDisplayID()) == .success
            }
            warpedLockAt=now()
            guard CGAssociateMouseAndMouseCursorPosition(0) == .success,
                  CGWarpMouseCursorPosition(parked) == .success else{
                releaseControl();return
            }
        }
        nextVisibilityCheck=now()+0.012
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
            self.lastPositionCheck=now()
            if abs(p.x-self.parked.x)>1 || abs(p.y-self.parked.y)>1 {self.correctDrift()}
        }
    }
    func correctDrift(){
        lockRevision &+= 1
        corrections+=1
        if corrections==1 {controlLog.notice("local cursor drift detected; reasserting lock")}
        safeAt=now()+0.10
        guard corrections<=4,hiddenByUs,shield.window.isVisible,
              CGAssociateMouseAndMouseCursorPosition(0) == .success else{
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
        guard recoveryUntil==0,!turn.pending,now()>=safeAt,lockFresh(),locked(),VisibilityProbe.cursorAbsent(),locked(),lockFresh() else{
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
        recoveryUntil=0;preparing=false;lockRevision &+= 1
        CGWarpMouseCursorPosition(anchor)
        if shield.extraHide {
            CGDisplayShowCursor(CGMainDisplayID())
            shield.extraHide=false
        }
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
        let firstCrossing = !motion.crossed
        let d=turn.wrap(motion.add(dx,dy))
        pendingMove=d
        if !channel.send(d) || (firstCrossing && motion.crossed) || now()-channel.lastAck>1 || now()-lastCheckpoint>=0.012 {flushMotion()}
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
        waitingInput=TransferBuffer();ackDeadline=0
        motion=Motion();lastCheckpoint=0
    }
}
