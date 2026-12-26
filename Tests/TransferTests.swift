import AppKit

@main struct TransferTests {
    static func main(){
        var held=[Int:CGEvent]()
        func change(_ code:Int,_ flags:CGEventFlags){
            let e=CGEvent(keyboardEventSource:nil,virtualKey:UInt16(code),keyDown:true)!
            e.type = .flagsChanged;e.flags=flags
            ModifierKeys.update(e,&held)
        }
        for (code,mask) in [(55,CGEventFlags.maskCommand),(54,.maskCommand),(56,.maskShift),
                            (60,.maskShift),(58,.maskAlternate),(61,.maskAlternate),
                            (59,.maskControl),(62,.maskControl),(63,.maskSecondaryFn)] {
            change(code,[]);precondition(held.isEmpty)
            change(code,mask);change(code,mask)
            precondition(held.count==1 && ModifierKeys.flags(held)==mask)
            change(code,[]);precondition(held.isEmpty)
        }
        change(56,[.maskShift,CGEventFlags(rawValue:2)])
        change(60,[.maskShift,CGEventFlags(rawValue:6)])
        change(56,[.maskShift,CGEventFlags(rawValue:4)])
        precondition(held.count==1 && held[60] != nil)
        change(55,[.maskCommand,.maskShift])
        change(60,.maskCommand)
        precondition(ModifierKeys.flags(held) == .maskCommand)
        change(55,[])
        precondition(held.isEmpty)
        var buffer=TransferBuffer()
        for input:TransferInput in [.move(2,3),.move(1,0),.move(-3,0),.event(Data([1])),.move(-1,0),.event(Data([2]))] {
            precondition(buffer.append(input))
        }
        let list=buffer.take()
        guard list.count==5,case .move(3,3)=list[0],case .move(-3,0)=list[1],
              case .event(let a)=list[2],case .move(-1,0)=list[3],case .event(let b)=list[4],
              a==Data([1]),b==Data([2]),buffer.take().isEmpty else{fatalError("order")}
        for _ in 0..<1024 {precondition(buffer.append(.event(Data([3]))))}
        precondition(!buffer.append(.event(Data([3]))))
        precondition(buffer.take().count==1024)
        precondition(!buffer.append(.event(Data(count:65526))))
        print("modifier release, both sides, repeated flags, transfer order and limits passed")
    }
}
