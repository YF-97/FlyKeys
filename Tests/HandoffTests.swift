var host=Handoff(), pad=Handoff()
for i in UInt64(1)...10000 {
    host.initiate()
    let (n,p)=Handoff.parse(host.wrap(Data([1])))!
    precondition(n==i && p==Data([1]) && host.pending && pad.accept(n))
    precondition(!pad.accept(n))
    host.acknowledge()
    precondition(!host.pending)
    let release=pad.wrap(Data([4]))
    pad.end();host.end()
    precondition(!pad.accept(n))
    precondition(Handoff.parse(release)!.0==n && !host.active)
}
precondition(Handoff.parse(Data([10,1]))==nil)
print("10000 handoff cycles and duplicate rejection passed")
