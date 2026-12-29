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
extension Tool {
    func hidePointer()->Bool{
        if hiddenByUs{return true}
        let result=CGDisplayHideCursor(CGMainDisplayID())
        hiddenByUs=result == .success
        if !hiddenByUs {controlLog.error("hide failed: \(result.rawValue)")}
        return hiddenByUs
    }
    func revealPointer(){
        guard hiddenByUs else{return}
        if CGDisplayShowCursor(CGMainDisplayID()) == .success {hiddenByUs=false}
        else {controlLog.error("show failed")}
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
