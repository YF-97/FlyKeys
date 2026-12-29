import AppKit
import Network

extension Tool {
    @objc func listen(){start("pad","")}
    @objc func connectPeer(){start("host","")}
    @objc func forget(){
        let a=NSAlert();a.messageText="忘记当前设备？";a.informativeText="重新配对时，另一端也要点忘记配对。"
        a.addButton(withTitle:"忘记");a.addButton(withTitle:"取消")
        guard a.runModal() == .alertFirstButtonReturn else{return}
        stop()
        do{if readSecret() != nil {try FileManager.default.removeItem(at:secretURL)}
            prefs.removeObject(forKey:"direct")
            status="已忘记设备";refresh()
        }catch{status="无法移除配对记录";refresh()}
    }
    func start(_ mode:String,_ ip:String){
        if role==mode && manualIP==ip && !paused && (listener != nil || browser != nil || link != nil){refresh();return}
        shutdown()
        guard access(mode=="host") else{settings();return}
        paused=false;role=mode;manualIP=ip
        prefs.set(mode,forKey:"lastRole");prefs.set(mode,forKey:"role");prefs.set(ip,forKey:"direct")
        begin()
    }
    func begin(){
        guard !paused,!role.isEmpty else{return}
        secret=readSecret()
        let name=serviceName(secret)
        if receiver {
            do{
                let p=secret.map{parameters($0)} ?? NWParameters.tcp
                p.allowLocalEndpointReuse=true
                let s=try NWListener(using:p,on:port)
                listener=s
                s.service=NWListener.Service(name:name,type:serviceType)
                s.newConnectionHandler={ [weak self,weak s] c in
                    guard let self,let s,!self.paused,self.listener===s,self.link==nil else{c.cancel();return}
                    self.attach(c)
                }
                s.stateUpdateHandler={ [weak self,weak s] state in
                    guard let self,let s,self.listener===s else{return}
                    if case .failed = state {self.resetNetwork();self.status="监听失败，请退出旧版";self.refresh()}
                }
                s.start(queue:.main)
                status=secret==nil ? "等待主机发现":"等待已配对主机"
            }catch{status="监听失败，检查端口"}
        } else if !manualIP.isEmpty {
            dial(.hostPort(host:NWEndpoint.Host(manualIP),port:port))
        } else {
            status=secret==nil ? "正在发现附近的平板…":"正在寻找已配对平板…"
            let b=NWBrowser(for:.bonjour(type:serviceType,domain:nil),using:.tcp)
            browser=b
            b.browseResultsChangedHandler={ [weak self,weak b] results,_ in
                guard let self,let b,self.browser===b else{return}
                self.endpoints=results.compactMap{
                    if case let .service(n,_,_,_)=$0.endpoint, self.secret==nil ? n.hasPrefix("Pair-"):n==name{return $0.endpoint}
                    return nil
                }
                self.tryDial()
            }
            b.stateUpdateHandler={ [weak self,weak b] st in
                guard let self,let b,self.browser===b else{return}
                if case .failed=st {self.resetNetwork();self.status="发现失败，检查局域网权限";self.refresh()}
            }
            b.start(queue:.main)
        }
        refresh()
    }
    func tryDial(){
        guard !paused,link==nil,!endpoints.isEmpty,now()>retry else{return}
        dial(endpoints[attempt%endpoints.count]);attempt &+= 1
    }
    func dial(_ ep:NWEndpoint){
        attach(NWConnection(to:ep,using:secret.map{parameters($0)} ?? .tcp))
    }
    func attach(_ c:NWConnection){
        guard !paused,link==nil else{c.cancel();return}
        let l=Link(c);link=l;status="正在连接…";refresh()
        l.receive={ [weak self,weak l] d in
            guard let self,let l,self.link===l,!self.paused else{return}
            if self.secret==nil {self.pair(d)} else{self.packet(d)}
        }
        l.change={ [weak self,weak l] ok in
            guard let self,let l,self.link===l else{return}
            if !ok {
                self.detach();self.status="连接断开 · 自动重试中"
            } else if self.secret==nil {
                let exchange=Exchange();self.exchange=exchange
                l.send(Data([30])+exchange.publicData)
            } else {
                self.status="正在确认两端版本…"
                l.send(Data([8,3]))
                DispatchQueue.main.asyncAfter(deadline:.now()+3){[weak self,weak l] in
                    guard let self,let l,self.link===l,!self.compatible else{return}
                    controlLog.error("handshake timeout; retaining role and retrying")
                    l.close()
                }
            }
            self.refresh()
        }
        l.start()
    }
    func pair(_ data:Data){
        guard let l=link else{return}
        if data==Data([31]), candidate != nil {otherOK=true;finishPair();return}
        guard data.first==30,data.count==33,let ex=exchange,candidate==nil,
              let (key,check)=try? ex.agree(Data(data.dropFirst())) else{l.close();return}
        candidate=key
        let a=NSAlert();prompt=a
        a.messageText="两台设备显示的字符一致吗？"
        a.informativeText="仅在两端一致时允许共享键鼠，无需输入。"
        let field=NSTextField(labelWithString:check);field.isSelectable=true;field.font = .monospacedSystemFont(ofSize:22,weight:.medium);field.sizeToFit();a.accessoryView=field
        a.addButton(withTitle:"一致，允许");a.addButton(withTitle:"取消")
        settings()
        a.beginSheetModal(for:panel!){ [weak self,weak l] response in
            guard let self,let l,self.link===l else{return}
            self.prompt=nil
            guard response == .alertFirstButtonReturn else{self.stop();return}
            self.localOK=true;l.send(Data([31]))
            self.status="等待另一端确认";self.refresh();self.finishPair()
        }
    }
    func finishPair(){
        guard localOK,otherOK,let d=candidate,let l=link else{return}
        do{try saveSecret(d)}catch{stop();status="保存配对失败";refresh();return}
        // Let the last confirmation drain before switching to TLS.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){[weak self,weak l] in
            guard let self,let l,self.link===l else{return}
            self.resetNetwork();self.begin()
        }
    }
    func detach(){
        compatible=false;supportsVertical=false;supportsTrace=false;hideHints()
        releaseControl()
        revealPointer()
        turn=Handoff()
        removeTap()
        armed=false;blockedButton=nil;withheldButtons.removeAll();withheldEscape=false
        channel.close()
        resetMotion()
        let old=link;link=nil;old?.receive={_ in};old?.close();rtt="—";pings.removeAll();repair=TailRepair()
        if let a=prompt {panel?.endSheet(a.window)}
        prompt=nil;candidate=nil;exchange=nil;localOK=false;otherOK=false
        retry=now()+1
    }
    func resetNetwork(){
        let server=listener, discovery=browser
        listener=nil;browser=nil;endpoints=[]
        server?.newConnectionHandler=nil
        server?.cancel();discovery?.cancel()
        detach()
    }
    func shutdown(){paused=true;resetNetwork();role="";status="已停止";refresh()}
    @objc func stop(){controlLog.notice("explicit stop pad=\(self.receiver)");prefs.removeObject(forKey:"role");shutdown()}
    @objc func toggleConnection(){
        guard now()-lastToggle>0.55 else{return}
        lastToggle=now()
        if !role.isEmpty {stop();return}
        guard let mode=prefs.string(forKey:"lastRole"),["host","pad"].contains(mode) else{
            status="请选择主机或平板";settings();return
        }
        start(mode,prefs.string(forKey:"direct") ?? "")
    }
    func tick(){
        guard !paused,!sleeping else{return}
        if online,let tap,!CGEvent.tapIsEnabled(tap:tap) {
            releaseControl()
            CGEvent.tapEnable(tap:tap,enable:true)
            if !CGEvent.tapIsEnabled(tap:tap) {link?.close();return}
            rearm()
        }
        guard let l=link else{
            if now()>retry && !role.isEmpty {
                if readSecret() != secret {resetNetwork();begin()}
                else if listener==nil && browser==nil {begin()} else{tryDial()}
            }
            return
        }
        if now()-l.last > (candidate != nil ? 90:(l.ready && secret != nil ? 3:8)) {l.close();return}
        if online && !receiver {
            if firstReadyAt>0 {
                let t=now()
                settledTicks=t-previousTick<0.60 ? settledTicks+1:0
                previousTick=t
                if t>=firstReadyAt && settledTicks>=2 {
                    firstReadyAt = -1
                    rearm()
                    status="平板已连接";refresh()
                    controlLog.notice("host ready after startup")
                }
            }
            guard pings.count<6 else{l.close();return}
            pings.append(now())
            l.send(Data([5]))
        }
    }
}
