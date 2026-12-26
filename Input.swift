import CoreGraphics
import Foundation

// Owned by the main thread and scoped to a single handoff. Never replay a
// button press. Keep changes of direction and input barriers in original order.
enum TransferInput {
    case move(Double,Double)
    case event(Data)
}
struct TransferBuffer {
    private var inputs=[TransferInput]()
    private var bytes=0
    mutating func append(_ input:TransferInput)->Bool {
        if case let .move(dx,dy)=input,case let .move(x,y)?=inputs.last,
           dx*x>=0,dy*y>=0 {
            inputs[inputs.count-1] = .move(dx+x,dy+y)
            return true
        }
        guard inputs.count<1024 else{return false}
        if case let .event(data)=input {
            guard data.count<=65525,bytes+data.count<=262144 else{return false}
            bytes+=data.count
        }
        inputs.append(input)
        return true
    }
    mutating func take()->[TransferInput] {
        let result=inputs
        self=TransferBuffer()
        return result
    }
}

// flagsChanged describes the state AFTER the change. The press may have
// happened on the other computer, so counting transitions is incorrect.
enum ModifierKeys {
    // Left/right modifier bits from IOKit/hidsystem/IOLLEvent.h.
    private static let groups:[(CGEventFlags,Int,Int,UInt64,UInt64)]=[
        (.maskCommand,55,54,0x08,0x10),(.maskShift,56,60,0x02,0x04),
        (.maskAlternate,58,61,0x20,0x40),(.maskControl,59,62,0x01,0x2000)
    ]
    static func update(_ e:CGEvent,_ held:inout [Int:CGEvent]) {
        let key=Int(e.getIntegerValueField(.keyboardEventKeycode))
        if key==63 {held[key]=e.flags.contains(.maskSecondaryFn) ? e:nil;return}
        guard let (mask,left,right,l,r)=groups.first(where:{$0.1==key || $0.2==key}) else{return}
        guard e.flags.contains(mask) else{held[left]=nil;held[right]=nil;return}
        let bits=e.flags.rawValue & (l|r)
        if bits==0 {held[key]=e;return}
        if bits & l == 0 {held[left]=nil}
        if bits & r == 0 {held[right]=nil}
        if bits & (key==left ? l:r) != 0 {held[key]=e}
    }
    static func flags(_ held:[Int:CGEvent])->CGEventFlags {
        var flags=CGEventFlags()
        for (mask,l,r,_,_) in groups where held[l] != nil || held[r] != nil {flags.insert(mask)}
        if held[63] != nil {flags.insert(.maskSecondaryFn)}
        return flags
    }
}
