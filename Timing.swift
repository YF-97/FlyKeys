import Foundation
import OSLog

// Durations only. No event contents or screen coordinates are collected.
struct Timing {
    private var count=0,over20=0,over50=0,over100=0
    private var peak=0.0
    mutating func add(_ seconds:Double) {
        guard seconds.isFinite,seconds>=0 else{return}
        count+=1;peak=max(peak,seconds)
        if seconds>=0.020 {over20+=1}
        if seconds>=0.050 {over50+=1}
        if seconds>=0.100 {over100+=1}
    }
    var report:String {"\(count)/\(Int(peak*1000))/\(over20)/\(over50)/\(over100)"}
}
struct TurnTiming {
    var position=Timing(),press=Timing(),started=0.0,confirmed=0.0
    var input=Timing(),send=Timing(),probe=Timing(),timer=Timing(),heartbeat=Timing()
    var arrival=Timing(),inject=Timing(),delivery=Timing()
    var lastTimer=0.0,lastMotion=0.0,merged=0
    mutating func tick(_ t:Double) {
        if lastTimer>0 {timer.add(t-lastTimer)}
        lastTimer=t
    }
    mutating func received(_ t:Double) {
        // This includes the user's own pauses. Never label it as network RTT.
        if lastMotion>0 {arrival.add(t-lastMotion)}
        lastMotion=t
    }
    func log(_ receiver:Bool){
        let text=receiver ? "pad motionGap=\(arrival.report) udpQueue=\(delivery.report) inject=\(inject.report) merged=\(merged)" :
            "host handoffMs=\(confirmed>started ? Int((confirmed-started)*1000):-1) location=\(position.report) clickCheck=\(press.report) inputLag=\(input.report) sendCall=\(send.report) cursorProbe=\(probe.report) mainTick=\(timer.report) rtt=\(heartbeat.report)"
        controlLog.notice("timing samples/maxMs/20+/50+/100+ \(text,privacy:.public)")
    }
}
