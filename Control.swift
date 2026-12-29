import AppKit
import OSLog

let controlLog=Logger(subsystem:"studio.yunfei.FlyKeys",category:"handoff")
let injected:Int64=0x464C594B455953
struct Handoff {
    private(set) var id:UInt64=0
    private(set) var active=false
    private(set) var pending=false
    mutating func initiate(){
        id &+= 1
        active=true;pending=true
    }
    mutating func accept(_ n:UInt64)->Bool{
        guard n>id,!active else{return false}
        id=n;active=true;pending=false;return true
    }
    mutating func end(){active=false;pending=false}
    mutating func acknowledge(){pending=false}
    func wrap(_ d:Data)->Data{
        var n=id.bigEndian
        return Data([10])+Data(bytes:&n,count:8)+d
    }
    static func parse(_ d:Data)->(UInt64,Data)?{
        guard d.count>=10,d.first==10 else{return nil}
        let n=d.withUnsafeBytes{$0.loadUnaligned(fromByteOffset:1,as:UInt64.self).bigEndian}
        return (n,Data(d.dropFirst(9)))
    }
}
// Private CoreGraphics connection property used by Synergy/Deskflow: lets
// CGDisplayHideCursor/ShowCursor take effect even when another app is active.
@_silgen_name("_CGSDefaultConnection") private func _CGSDefaultConnection() -> UInt32
@_silgen_name("CGSSetConnectionProperty") private func CGSSetConnectionProperty(_ cid:UInt32,_ target:UInt32,_ key:CFString,_ value:CFTypeRef) -> CGError
@_silgen_name("CGSetLocalEventsSuppressionInterval") func setSuppressionInterval(_ interval:Double)
@_silgen_name("CGCursorIsVisible") func cursorIsVisible() -> Int32
extension Tool {
    @discardableResult
    func enableBackgroundCursor()->CGError{
        let key="SetsCursorInBackground" as CFString
        return CGSSetConnectionProperty(_CGSDefaultConnection(),_CGSDefaultConnection(),key,kCFBooleanTrue)
    }
    func displayContaining(_ p:CGPoint)->CGDirectDisplayID {
        var id:CGDirectDisplayID=CGMainDisplayID()
        var count:UInt32=0
        if CGGetDisplaysWithPoint(p,1,&id,&count) == .success,count>0 {return id}
        return CGMainDisplayID()
    }
    func hidePointer(force:Bool=false)->Bool{
        if !force && hiddenByUs{return true}
        if hideDepth==0 {
            let p=CGEvent(source:nil)?.location ?? parked
            hiddenDisplay=displayContaining(p)
        }
        _ = enableBackgroundCursor()
        // WindowServer occasionally drops a hide request while the pointer is
        // frozen or the shield window is still taking focus; keep asking until
        // the cursor reports hidden (bounded) so a dropped request never leaves
        // the arrow visible on the host screen.
        for _ in 0..<8 {
            guard CGDisplayHideCursor(hiddenDisplay) == .success else{break}
            hideDepth+=1
            if cursorIsVisible() == 0 {break}
        }
        // Re-associating right after the hide call works around WindowServer
        // ignoring a hide while the pointer is frozen (same as Deskflow).
        _ = CGAssociateMouseAndMouseCursorPosition(1)
        return hiddenByUs
    }
    func revealPointer(){
        guard hiddenByUs else{return}
        while hideDepth>0 {
            if CGDisplayShowCursor(hiddenDisplay) == .success {hideDepth-=1}
            else {controlLog.error("show failed display=\(self.hiddenDisplay)");break}
        }
        if hideDepth==0 {_ = CGAssociateMouseAndMouseCursorPosition(1)}
    }
    func post(_ e:CGEvent){
        e.setIntegerValueField(.eventSourceUserData,value:injected)
        e.post(tap:.cghidEventTap)
    }
    func releaseControl(){
        if remote {link?.send(turn.wrap(Data([4])))}
        leave()
    }
    func localPadEvent(_ e:CGEvent)->Bool{
        if e.getIntegerValueField(.eventSourceUserData)==injected{return false}
        let button=e.getIntegerValueField(.mouseEventButtonNumber)
        if ups.contains(e.type),withheldButtons.remove(button) != nil {return true}
        if moves.contains(e.type),e.type != .mouseMoved,withheldButtons.contains(button) {return true}
        if downs.contains(e.type) {withheldButtons.remove(button)}
        let escape=(e.type == .keyDown || e.type == .keyUp) && e.getIntegerValueField(.keyboardEventKeycode)==53
        if escape && withheldEscape {
            if e.type == .keyUp {withheldEscape=false;return true}
            if e.getIntegerValueField(.keyboardEventAutorepeat) != 0 {return true}
            withheldEscape=false
        }
        if remote {
            // A touchpad can emit stray movement or momentum without an
            // intentional local action. Swallow it while the host is active.
            // Only a local click, Esc or a key press may reclaim the pad.
            if moves.contains(e.type) || e.type == .scrollWheel || ups.contains(e.type) {return true}
            if downs.contains(e.type) {
                withheldButtons.insert(button)
                if !localTakeover {return true}
                controlLog.notice("pad local takeover click")
            } else if escape && e.type == .keyDown {
                withheldEscape=true
                controlLog.notice("pad local takeover escape")
            } else if e.type == .keyDown {
                controlLog.notice("pad local takeover key")
            } else {
                return true
            }
            releaseControl();revealPointer()
            return true
        }
        if moves.contains(e.type) || downs.contains(e.type) || e.type == .keyDown {revealPointer()}
        return false
    }
    func receiveControl(_ d:Data){
        guard online,let (n,payload)=Handoff.parse(d),let kind=payload.first else{return}
        if kind==1 && receiver {
            guard payload.count==17,turn.accept(n) else{return}
            let p=coords(payload)
            guard let direction=Side(wire:p.x),!direction.vertical || supportsVertical,p.y.isFinite else{releaseControl();return}
            timing=TurnTiming()
            resetMotion()
            side=direction;area=CGDisplayBounds(CGMainDisplayID())
            pos=side.entry(area,p.y)
            startRenderer()
            revealPointer()
            guard CGWarpMouseCursorPosition(pos) == .success else{releaseControl();return}
            let offset=side.axis(pos)-side.axis(area.origin)
            let length=side.vertical ? area.height:area.width
            link?.send(turn.wrap(supportsTrace ? frame(7,offset,length):Data([7])))
            controlLog.notice("pad accepted \(n)")
            refreshIcon();return
        }
        guard remote,turn.id==n else{return}
        if kind==4 {
            controlLog.notice("peer returned control")
            leave();return
        }
        if kind==7 && !receiver {confirmTransfer(payload);return}
        if receiver {inject(payload)}
    }
}
