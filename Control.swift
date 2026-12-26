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
        // Local clicks take precedence. End the remote turn before delivering them.
        if remote {
            if downs.contains(e.type) || (e.type == .keyDown && e.getIntegerValueField(.keyboardEventKeycode)==53) {
                controlLog.notice("pad local takeover")
                releaseControl()
            }else if moves.contains(e.type) || e.type == .scrollWheel || ups.contains(e.type) {
                return true
            }
        }
        if moves.contains(e.type) || downs.contains(e.type) || e.type == .keyDown {revealPointer()}
        return false
    }
    func receiveControl(_ d:Data){
        guard online,let (n,payload)=Handoff.parse(d),let kind=payload.first else{return}
        if kind==1 && receiver {
            guard payload.count==17,turn.accept(n) else{return}
            let p=coords(payload)
            guard p.y.isFinite,p.x.isFinite else{releaseControl();return}
            resetMotion()
            right=p.x>0;area=CGDisplayBounds(CGMainDisplayID())
            pos=CGPoint(x:right ? area.minX+5:area.maxX-6,y:area.minY+clamp(p.y,0,1)*(area.height-1))
            revealPointer()
            guard CGWarpMouseCursorPosition(pos) == .success else{releaseControl();return}
            link?.send(turn.wrap(Data([7])))
            controlLog.notice("pad accepted \(n)")
            refresh();return
        }
        guard remote,turn.id==n else{return}
        if kind==4 {leave();return}
        if kind==7 && !receiver {turn.acknowledge();controlLog.notice("host acknowledged \(n)");return}
        if receiver {inject(payload)}
    }
}
