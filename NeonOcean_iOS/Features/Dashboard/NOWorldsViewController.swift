import UIKit
import LocalAuthentication

@MainActor
final class NOWorldsViewController:NODeviceAwareViewController {
    private let rows=UIStackView()
    private let message=NOComponents.label("",secondary:true)
    private var listing:NOWorlds.Listing?
    private var summaries:[String:NOWorlds.BackgroundPage]=[:]
    private var generation:UUID?
    private var deviceID:UUID?
    private var inFlight:UUID?
    private var visible=false
    private var built=false
    private var attempted=false
    private var poll:Task<Void,Never>?
    private var eventPoll:Task<Void,Never>?
    private var eventPollIndex=0
    private var lastEventListRefresh:Date?
    private let universeOceans=["pacific","atlantic","indian","arctic","southern"]
    private lazy var refresh=NOComponents.button(NOL10n.text("device.refresh"),symbol:"arrow.clockwise"){ [weak self] in self?.load() }
    private lazy var reconnect=NOComponents.button(NOL10n.text("ble.reconnect"),symbol:"antenna.radiowaves.left.and.right"){ [weak self] in self?.deviceSession.reconnect() }
    private lazy var create=NOComponents.button(NOL10n.text("worlds.create"),symbol:"plus"){ [weak self] in
        guard let self,self.canRun,self.listing?.busy==false else { return }
        self.navigationController?.pushViewController(NOOceanSetupViewController(deviceSession:self.deviceSession,additionalWorld:true),animated:true)
    }
    private var canRun:Bool {
        let s=deviceSession.snapshot
        return visible && inFlight==nil && generation != nil && s.connectionGeneration==generation && s.details?.stableID==deviceID && s.worldsSupported && s.canQueryLife && s.canQueryScene
    }
    private var key:String? { deviceID.map{"neonocean.world.switch.pending."+$0.uuidString.lowercased()} }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("worlds.title"))
        heading(NOL10n.text("worlds.title"),detail:NOL10n.text("worlds.hint"))
        addDeviceStatus()
        rows.axis = .vertical;rows.spacing=10
        add(message);add(refresh);add(reconnect);add(create);add(rows)
        built=true;renderDevice(deviceSession.snapshot)
    }
    override func viewWillAppear(_ animated:Bool) {
        visible=true;attempted=false
        super.viewWillAppear(animated)
        startEventPolling()
        renderDevice(deviceSession.snapshot)
    }
    override func viewWillDisappear(_ animated:Bool) {
        visible=false;poll?.cancel();poll=nil
        eventPoll?.cancel();eventPoll=nil
        super.viewWillDisappear(animated)
    }
    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        guard built else { return }
        if generation != snapshot.connectionGeneration || deviceID != snapshot.details?.stableID {
            generation=snapshot.connectionGeneration;deviceID=snapshot.details?.stableID;listing=nil;inFlight=nil;attempted=false;summaries.removeAll()
            poll?.cancel();poll=nil
            eventPollIndex=0
            lastEventListRefresh=nil
        }
        draw()
        if canRun && !attempted { load() }
    }
    private func queueCamera(_ mode:String) {
        guard canRun,let generation else { return }
        let id=UUID()
        inFlight=id;draw()
        Task { [weak self] in
            guard let self else { return }
            do {
                let rendered=try await self.deviceSession.queueObservationCamera(mode:mode,generation:generation)
                guard self.inFlight==id else { return }
                self.message.text=NOL10n.text(rendered ? "observe.camera.rendered" : "observe.camera.queued")
            } catch {
                guard self.inFlight==id else { return }
                self.message.text=NOL10n.text("observe.camera.unconfirmed")
            }
            self.inFlight=nil;self.draw()
        }
    }
    private func title(_ row:NOWorlds.Entry)->String {
        if let name=row.name { return name }
        guard let config=row.config else { return NOL10n.text("worlds.legacy") }
        let key="worlds.biome."+config.biomeId
        let value=NOL10n.text(key)
        return value==key ? config.biomeId:value
    }
    private func draw() {
        refresh.isEnabled=canRun
        reconnect.isHidden=deviceSession.snapshot.phase == .ready
        reconnect.isEnabled=deviceSession.snapshot.canStart
        create.isEnabled=canRun && listing?.busy==false && (listing.map{$0.worlds.count<$0.limit} ?? false)
        NOLifePresentation.clear(rows)
        guard let listing else { return }
        drawUniverse(listing)
        for row in listing.worlds + (listing.archivedWorlds ?? []) {
            var views:[UIView]=[NOComponents.label(title(row),style:.headline),
                NOComponents.label(NOL10n.text("worlds.state."+row.state)+" · "+NOL10n.text("setup.population")+": "+String(row.population),secondary:true)]
            if row.id==listing.activeWorldId,let observation=listing.observationV1 {
                views.append(NOComponents.label(NOL10n.text(observation.headless ? "worlds.observation.headless" : observation.frameReady ? "worlds.observation.ready" : "worlds.observation.waiting"),secondary:true))
                if observation.frameReady,
                   deviceSession.snapshot.details?.authorization?.role == .owner,
                   deviceSession.snapshot.dashboard.info?.capabilities.contains("observe_camera_v1")==true {
                    for mode in ["manual","auto"] {
                        let button=NOComponents.button(NOL10n.text("observe.mode."+mode),symbol:mode=="auto" ? "video" : "hand.point.up") { [weak self] in self?.queueCamera(mode) }
                        button.isEnabled=canRun && !listing.busy
                        button.accessibilityHint=NOL10n.text("observe.camera.hint")
                        views.append(button)
                    }
                }
                if observation.frameReady, let overview=observation.overview {
                    let mode=NOL10n.text("observe.mode."+overview.mode)
                    let status=NOL10n.text("observe.target."+overview.targetStatus)
                    let count=NOL10n.text("observe.visible")+" "+String(overview.visibleCount)+"/"+String(overview.totalCount)
                    let label=NOComponents.label(mode+" · "+status+" · "+count,secondary:true)
                    label.accessibilityLabel=mode+", "+status+", "+count
                    views.append(label)
                }
            }
            if let background=row.backgroundV1 {
                views.append(NOComponents.label(NOL10n.text("worlds.background.state."+background.state)+" · "+NOL10n.text("worlds.background.policy."+background.policy),secondary:true))
                if background.retiring==true {
                    views.append(NOComponents.label(NOL10n.text("worlds.background.retiring"),secondary:true))
                }
                if let live=background.livePopulation,background.state=="background" || background.retiring==true {
                    views.append(NOComponents.label(NOL10n.text("worlds.background.livePopulation")+": "+String(live),secondary:true))
                }
                if let stamp=background.snapshotId,stamp>0 {
                    views.append(NOComponents.label(NOL10n.text("worlds.background.committedSnapshot")+": #"+String(stamp),secondary:true))
                }
                if let ticks=background.completedTicks {
                    views.append(NOComponents.label(NOL10n.text("worlds.background.ticks")+": "+String(ticks),secondary:true))
                }
                if let debt=background.debtSeconds {
                    views.append(NOComponents.label(NOL10n.text("worlds.background.debt")+": "+debt.formatted(.number.precision(.fractionLength(2)))+" s",secondary:true))
                }
                if let reason=background.reason {
                    views.append(NOComponents.label(NOL10n.text("worlds.background.reason."+reason),secondary:true))
                }
                if row.id != listing.activeWorldId && row.state=="paused" {
                    let policy=background.policy=="continue" ? "sleep" : "continue"
                    let button=NOComponents.button(NOL10n.text("worlds.background.action."+policy)) { [weak self] in self?.confirmBackground(row,policy:policy) }
                    button.isEnabled=canRun && !listing.busy && background.retiring != true
                    views.append(button)
                }
            }
            if let rate=row.timeScale,let mode=row.mode {
                views.append(NOComponents.label(NOL10n.text("setup.mode."+mode)+" · "+String(rate)+"×",secondary:true))
            }
            if let stamp=row.savedAt,stamp<253402300800 {
                views.append(NOComponents.label(Date(timeIntervalSince1970:stamp).formatted(date:.abbreviated,time:.standard),secondary:true))
            }
            if row.id != listing.activeWorldId && row.state=="paused" {
                let button=NOComponents.button(NOL10n.text("worlds.switch"),symbol:"arrow.left.arrow.right"){ [weak self] in self?.confirm(row) }
                button.isEnabled=canRun && !listing.busy && row.backgroundV1?.retiring != true && row.backgroundV1?.state != "unavailable"
                views.append(button)
            }
            if listing.archiveLimit != nil {
                let rename=NOComponents.button(NOL10n.text("worlds.rename")) { [weak self] in self?.confirmMaintenance("world_rename",row:row) }
                rename.isEnabled=canRun && !listing.busy
                views.append(rename)
                if row.state=="archived" || (row.id != listing.activeWorldId && row.id != "legacy") {
                    let op=row.state=="archived" ? "world_restore" : "world_archive"
                    let button=NOComponents.button(NOL10n.text(row.state=="archived" ? "worlds.restore" : "worlds.archive")) { [weak self] in self?.confirmMaintenance(op,row:row) }
                    button.isEnabled=canRun && !listing.busy && (row.state=="archived" ? listing.worlds.count<listing.limit : (listing.archivedWorlds?.count ?? 0)<(listing.archiveLimit ?? 0))
                    views.append(button)
                }
            }
            if row.state != "archived",row.savedAt != nil,deviceSession.snapshot.dashboard.info?.capabilities.contains("background_summary_v1")==true {
                let read=NOComponents.button(NOL10n.text("worlds.background.summary")) { [weak self] in self?.readSummary(row.id,next:false) }
                read.isEnabled=canRun && !listing.busy
                views.append(read)
                if let page=summaries[row.id] {
                    if let stamp=page.savedAt {
                        views.append(NOComponents.label(NOL10n.text("worlds.background.snapshot")+": "+Date(timeIntervalSince1970:stamp).formatted(date:.abbreviated,time:.standard),secondary:true))
                    }
                    if let p=page.population { views.append(NOComponents.label(NOL10n.text("setup.population")+": "+String(p),secondary:true)) }
                    if let age=page.meanAgeSeconds { views.append(NOComponents.label(NOL10n.text("worlds.background.age")+": "+(age/86400).formatted(.number.precision(.fractionLength(2)))+" d",secondary:true)) }
                    if let health=page.meanHealth { views.append(NOComponents.label(NOL10n.text("worlds.background.health")+": "+health.formatted(.number.precision(.fractionLength(2))),secondary:true)) }
                    if let events=page.events {
                        views.append(NOComponents.label(NOL10n.text("worlds.background.events")+" · "+String(page.totalEvents ?? 0),secondary:true))
                        let scope=deviceID.map{$0.uuidString.lowercased()+"."+row.id}
                        let subscribed=scope.map{UserDefaults.standard.bool(forKey:"neonocean.background.events.preference."+$0)} ?? false
                        let readKey=scope.map{"neonocean.background.events.read.v1."+$0}
                        let inbox=NOWorlds.EventInbox(world:row.id,stored:readKey.flatMap{UserDefaults.standard.stringArray(forKey:$0)} ?? [])
                        let unread=Set(subscribed ? inbox.unread(events).map(\.eventId) : [])
                        if subscribed {
                            views.append(NOComponents.label(NOL10n.text("worlds.background.unreadPage")+" · "+String(unread.count),secondary:true))
                        }
                        for event in events {
                            let prefix=unread.contains(event.eventId) ? "● " : ""
                            if let deviceID,let stamp=page.snapshotId {
                                let route=NOWorlds.BackgroundEventRoute(device:deviceID,world:row.id,revision:listing.revision,snapshot:stamp,eventID:event.eventId)
                                let open=NOComponents.button(prefix+NOL10n.text(event.kind)+" · #"+String(event.sequence)) { [weak self] in self?.openEvent(route) }
                                open.isEnabled=canRun && !listing.busy
                                views.append(open)
                            }
                        }
                        if subscribed,let readKey,!unread.isEmpty {
                            let mark=NOComponents.button(NOL10n.text("worlds.background.markPageRead")) { [weak self] in
                                guard let self,self.canRun,self.listing?.revision==listing.revision,
                                      self.summaries[row.id]?.snapshotId==page.snapshotId,
                                      self.summaries[row.id]?.offset==page.offset,
                                      self.deviceID.map({$0.uuidString.lowercased()+"."+row.id}) == scope else { return }
                                var latest=NOWorlds.EventInbox(world:row.id,stored:UserDefaults.standard.stringArray(forKey:readKey) ?? [])
                                latest.markRead(events)
                                UserDefaults.standard.set(latest.seen,forKey:readKey)
                                self.draw()
                            }
                            mark.isEnabled=canRun && !listing.busy
                            views.append(mark)
                        }
                    }
                    if page.nextOffset != nil {
                        let more=NOComponents.button(NOL10n.text("worlds.background.next")) { [weak self] in self?.readSummary(row.id,next:true) }
                        more.isEnabled=canRun && !listing.busy
                        views.append(more)
                    }
                }
                if let deviceID {
                    let pref="neonocean.background.events.preference."+deviceID.uuidString.lowercased()+"."+row.id
                    let opted=UserDefaults.standard.bool(forKey:pref)
                    let supported=deviceSession.snapshot.dashboard.info?.capabilities.contains("background_events_v1")==true
                    let state=deliveryState(device:deviceID,world:row.id)
                    if opted && supported {
                        if state.needsReset {
                            views.append(NOComponents.label(NOL10n.text("worlds.background.feedGap"),secondary:true))
                            let reset=NOComponents.button(NOL10n.text("worlds.background.feedReset")) { [weak self] in self?.confirmFeedReset(device:deviceID,world:row.id) }
                            reset.isEnabled=canRun && !listing.busy
                            views.append(reset)
                        } else if state.pending>0 {
                            views.append(NOComponents.label(NOL10n.text("worlds.background.feedNew")+": "+String(state.pending),secondary:true))
                            let clear=NOComponents.button(NOL10n.text("worlds.background.feedClear")) { [weak self] in self?.clearFeedCount(device:deviceID,world:row.id) }
                            clear.isEnabled=canRun
                            views.append(clear)
                        }
                        if !state.needsReset,let recent=state.recent,!recent.isEmpty {
                            let history=NOComponents.button(NOL10n.text("worlds.background.feedRecent")) { [weak self] in self?.showDeliveredEvents(device:deviceID,world:row.id) }
                            history.isEnabled=canRun && !listing.busy
                            views.append(history)
                        }
                    }
                    let preference=NOComponents.button(NOL10n.text(opted ? "worlds.background.unsubscribe" : supported ? "worlds.background.feedSubscribe" : "worlds.background.subscribe")) { [weak self] in
                        guard let self,self.canRun,self.deviceID==deviceID,self.listing?.revision==listing.revision else { return }
                        UserDefaults.standard.set(!opted,forKey:pref)
                        self.draw()
                    }
                    preference.isEnabled=canRun
                    views.append(preference)
                }
            }
            rows.addArrangedSubview(NOComponents.card(views))
        }
    }
    private func drawUniverse(_ listing: NOWorlds.Listing) {
        guard let universe=listing.universeV1 else { return }
        var views:[UIView]=[
            NOComponents.label(NOL10n.text("universe.title"),style:.headline),
            NOComponents.label(NOL10n.text("universe.state."+universe.state),secondary:true),
            NOComponents.label(NOL10n.text("universe.progress")+": "+String(universe.progress)+"/"+String(universe.enabledOceanIds.count),secondary:true)
        ]
        if let error=universe.error {
            views.append(NOComponents.label(NOL10n.text("universe.error")+": "+error,secondary:true))
        }
        if universe.state=="selection_required" && canRun && !listing.busy {
            views.append(NOComponents.label(NOL10n.text("universe.selectHint"),secondary:true))
            for ocean in universeOceans {
                let button=NOComponents.button(oceanTitle(ocean),symbol:"water.waves") { [weak self] in self?.initializeUniverse(ocean) }
                button.isEnabled=canRun && !listing.busy
                views.append(button)
            }
        } else if universe.state=="blocked" && canRun && !listing.busy {
            let retry=NOComponents.button(NOL10n.text("universe.retry"),symbol:"arrow.clockwise") { [weak self] in self?.retryUniverse() }
            retry.isEnabled=canRun && !listing.busy
            views.append(retry)
        } else if !universe.completedOceanIds.isEmpty {
            let completed=universe.completedOceanIds.map(oceanTitle).joined(separator:", ")
            views.append(NOComponents.label(NOL10n.text("universe.completed")+": "+completed,secondary:true))
        }
        rows.addArrangedSubview(NOComponents.card(views))
    }
    private func oceanTitle(_ ocean:String) -> String {
        let key="universe.ocean."+ocean
        let value=NOL10n.text(key)
        return value==key ? ocean.capitalized : value
    }
    private func initializeUniverse(_ ocean:String) {
        guard canRun,let generation,let listing,!listing.busy,
              listing.universeV1?.state=="selection_required" else { return }
        let request=UUID(),id=UUID(),session=deviceSession,revision=listing.revision
        inFlight=id;draw()
        Task { [weak self] in
            guard let self else { return }
            defer { if self.inFlight==id { self.inFlight=nil;self.draw() } }
            do {
                let result=try await session.queryScene(.world(.universeInitialize(oceanId:ocean,request:request,revision:revision)),generation:generation)
                let projection=try NODeviceDecoder.decode(NOWorlds.Universe.self,from:result.bytes)
                guard projection.valid,self.inFlight==id,session.snapshot.connectionGeneration==generation else { throw NOSceneFailure.uncertain }
                self.message.text=NOL10n.text("universe.started")
                self.attempted=false
                self.inFlight=nil
                self.load()
            } catch {
                guard self.inFlight==id else { return }
                self.message.text=NOL10n.text("universe.failed")
            }
        }
    }
    private func retryUniverse() {
        guard canRun,let generation,let listing,!listing.busy,listing.universeV1?.state=="blocked" else { return }
        let request=UUID(),id=UUID(),session=deviceSession,revision=listing.revision
        inFlight=id;draw()
        Task { [weak self] in
            guard let self else { return }
            defer { if self.inFlight==id { self.inFlight=nil;self.draw() } }
            do {
                let result=try await session.queryScene(.world(.universeRetry(request:request,revision:revision)),generation:generation)
                let projection=try NODeviceDecoder.decode(NOWorlds.Universe.self,from:result.bytes)
                guard projection.valid,self.inFlight==id,session.snapshot.connectionGeneration==generation else { throw NOSceneFailure.uncertain }
                self.message.text=NOL10n.text("universe.retryStarted")
                self.attempted=false
                self.inFlight=nil
                self.load()
            } catch {
                guard self.inFlight==id else { return }
                self.message.text=NOL10n.text("universe.failed")
            }
        }
    }
    private func deliveryKey(device:UUID,world:String) -> String {
        "neonocean.background.events.delivery.v1."+device.uuidString.lowercased()+"."+world
    }
    private func deliveryState(device:UUID,world:String) -> NOWorlds.EventDeliveryState {
        guard let raw=UserDefaults.standard.data(forKey:deliveryKey(device:device,world:world)) else { return .init() }
        guard let state=try? JSONDecoder().decode(NOWorlds.EventDeliveryState.self,from:raw),state.valid(world:world) else {
            var state=NOWorlds.EventDeliveryState()
            state.needsReset=true
            return state
        }
        return state
    }
    private func saveDelivery(_ state:NOWorlds.EventDeliveryState,device:UUID,world:String) {
        guard state.valid(world:world),let raw=try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(raw,forKey:deliveryKey(device:device,world:world))
    }
    private func showDeliveredEvents(device:UUID,world:String) {
        guard canRun,deviceID==device,let row=listing?.worlds.first(where:{$0.id==world}),listing?.busy==false else { return }
        let state=deliveryState(device:device,world:world)
        guard !state.needsReset,let events=state.recent,!events.isEmpty else { return }
        let lines=events.suffix(10).reversed().map {
            NOL10n.text($0.kind)+" · #"+String($0.sequence)+" · "+$0.lifeTime.formatted(.number.precision(.fractionLength(2)))+" s"
        }
        let alert=UIAlertController(title:title(row),message:NOL10n.text("worlds.background.feedRecentHint")+"\n"+lines.joined(separator:"\n"),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default))
        present(alert,animated:true)
    }
    private func clearFeedCount(device:UUID,world:String) {
        guard canRun,deviceID==device,listing?.worlds.contains(where:{$0.id==world})==true else { return }
        var state=deliveryState(device:device,world:world)
        state.pending=0
        saveDelivery(state,device:device,world:world);draw()
    }
    private func confirmFeedReset(device:UUID,world:String) {
        guard canRun,deviceID==device,listing?.worlds.contains(where:{$0.id==world})==true else { return }
        let alert=UIAlertController(title:NOL10n.text("worlds.background.feedReset"),message:NOL10n.text("worlds.background.feedResetHint"),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self] _ in
            guard let self,self.canRun,self.deviceID==device,self.listing?.worlds.contains(where:{$0.id==world})==true else { return }
            self.saveDelivery(.init(),device:device,world:world)
            self.draw()
        })
        present(alert,animated:true)
    }
    private func startEventPolling() {
        guard eventPoll==nil else { return }
        eventPoll=Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for:.seconds(15)) } catch { return }
                guard let self,self.visible else { return }
                await self.pollNextSubscription()
            }
        }
    }
    private func pollNextSubscription() async {
        guard canRun,presentedViewController==nil,UIApplication.shared.applicationState == .active,
              let device=deviceID,let generation,let listing,!listing.busy,
              deviceSession.snapshot.dashboard.info?.capabilities.contains("background_events_v1")==true else { return }
        if lastEventListRefresh.map({Date().timeIntervalSince($0)>=60 || Date()<$0}) ?? true {
            lastEventListRefresh=Date()
            load()
            return
        }
        let candidates=listing.worlds.filter {
            $0.savedAt != nil && UserDefaults.standard.bool(forKey:"neonocean.background.events.preference."+device.uuidString.lowercased()+"."+$0.id)
            && !deliveryState(device:device,world:$0.id).needsReset
        }
        guard !candidates.isEmpty else { return }
        let world=candidates[eventPollIndex % candidates.count].id
        eventPollIndex=(eventPollIndex+1)%candidates.count
        var state=deliveryState(device:device,world:world)
        let id=UUID()
        inFlight=id;draw()
        defer { if inFlight==id { inFlight=nil;draw() } }
        do {
            let result=try await deviceSession.queryBackgroundEvents(worldId:world,revision:listing.revision,cursor:state.cursor,generation:generation)
            guard !Task.isCancelled,visible,inFlight==id,deviceID==device,self.generation==generation,
                  self.listing?.revision==listing.revision,
                  UserDefaults.standard.bool(forKey:"neonocean.background.events.preference."+device.uuidString.lowercased()+"."+world) else { return }
            if !result.available && result.error=="world_changed" {
                lastEventListRefresh=nil
                return
            }
            try state.consume(result,world:world,revision:listing.revision,limit:10)
            saveDelivery(state,device:device,world:world)
        } catch {
            // No automatic cursor advance or reset after a transport failure.
        }
    }
    private func openEvent(_ route:NOWorlds.BackgroundEventRoute) {
        guard canRun,let deviceID,let listing,let page=summaries[route.world],
              let event=route.resolve(device:deviceID,listing:listing,page:page),
              let row=listing.worlds.first(where:{$0.id==route.world}) else {
            message.text=NOL10n.text("worlds.background.refreshSummary")
            return
        }
        let text = title(row)+"\n"+NOL10n.text("worlds.background.eventSequence") + ": " + String(event.sequence) + "\n" + NOL10n.text("worlds.background.eventLifeTime") + ": " + event.lifeTime.formatted(.number.precision(.fractionLength(2))) + " s\n" + NOL10n.text("worlds.background.eventCreature") + ": " + event.creatureId
        let alert=UIAlertController(title:NOL10n.text(event.kind),message:text,preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default))
        present(alert,animated:true)
    }
    private func readSummary(_ world:String,next:Bool) {
        guard canRun,let generation,let listing,!listing.busy,listing.worlds.contains(where:{$0.id==world}) else { return }
        let previous=summaries[world]
        guard !next || previous?.nextOffset != nil else { return }
        let stamp=next ? previous?.snapshotId : nil
        let offset=next ? previous?.nextOffset ?? 0 : 0
        let id=UUID(),session=deviceSession
        inFlight=id;draw()
        Task { [weak self] in
            guard let self else { return }
            defer { if self.inFlight==id { self.inFlight=nil;self.draw() } }
            do {
                let page=try await session.queryBackgroundSummary(worldId:world,revision:listing.revision,snapshotId:stamp,offset:offset,generation:generation)
                guard self.inFlight==id,session.snapshot.connectionGeneration==generation,self.listing?.revision==listing.revision else { return }
                self.summaries[world]=page
            } catch {
                guard self.inFlight==id else { return }
                self.summaries.removeValue(forKey:world)
                self.message.text=NOL10n.text("worlds.background.refreshSummary")
            }
        }
    }
    private func load() {
        guard canRun,let generation else { return }
        attempted=true
        let id=UUID(),session=deviceSession
        inFlight=id;draw()
        Task { [weak self] in
            guard let self else { return }
            defer { if self.inFlight==id { self.inFlight=nil;self.draw() } }
            do {
                let bytes=try await session.queryLife(.worldList,generation:generation)
                let value=try NODeviceDecoder.decode(NOWorlds.Listing.self,from:bytes)
                try value.validate()
                guard self.inFlight==id,session.snapshot.connectionGeneration==generation else { return }
                self.apply(value)
            } catch {
                guard self.inFlight==id else { return }
                self.message.text=NOL10n.text("setup.queryError")
            }
        }
    }
    private func apply(_ value:NOWorlds.Listing) {
        if listing?.revision != value.revision || listing?.activationEpoch != value.activationEpoch || listing?.activeWorldId != value.activeWorldId { summaries.removeAll() }
        lastEventListRefresh=Date()
        listing=value
        message.text=NOL10n.text(value.busy ? "worlds.transition":"worlds.hint")
        if let last=value.last, last.state=="failed" { message.text=NOL10n.text("worlds.failed") }
        if let key,let pending=UserDefaults.standard.string(forKey:key) {
            if value.last?.command.requestId.uuidString.lowercased()==pending && !value.busy {
                UserDefaults.standard.removeObject(forKey:key)
                message.text=NOL10n.text(value.last?.state=="completed" ? "worlds.completed":"worlds.failed")
            } else if !value.busy {
                // A fresh authoritative list permits a new explicit action, never a replay.
                UserDefaults.standard.removeObject(forKey:key)
                message.text=NOL10n.text("worlds.reconciled")
            }
        }
        if value.busy {
            if poll==nil {
                poll=Task { [weak self] in
                    for _ in 0..<30 {
                        do { try await Task.sleep(for:.seconds(4)) } catch { return }
                        guard let self,self.visible,self.listing?.busy==true else { return }
                        if self.canRun { self.load() }
                    }
                    self?.poll=nil
                }
            }
        } else { poll?.cancel();poll=nil }
        draw()
    }
    private func confirm(_ row:NOWorlds.Entry) {
        guard canRun,let listing,!listing.busy,let generation,let deviceID else { return }
        let alert=UIAlertController(title:NOL10n.text("worlds.switch"),message:NOL10n.text("worlds.switchHint")+"\n"+title(row),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default){ [weak self] _ in
            Task { @MainActor [weak self] in
                let auth=LAContext()
                var error:NSError?
                guard auth.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                    (try? await auth.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text("worlds.switch")))==true,
                    let self,self.canRun,self.generation==generation,self.deviceID==deviceID,self.listing?.revision==listing.revision,self.listing?.busy==false else { return }
                self.send(row.id,revision:listing.revision,generation:generation)
            }
        })
        present(alert,animated:true)
    }
    private func confirmMaintenance(_ op:String,row:NOWorlds.Entry) {
        guard canRun,let listing,!listing.busy,let generation,let deviceID else { return }
        let key=op=="world_rename" ? "worlds.rename" : op=="world_archive" ? "worlds.archive" : "worlds.restore"
        let alert=UIAlertController(title:NOL10n.text(key),message:NOL10n.text("worlds.maintenanceHint"),preferredStyle:.alert)
        if op=="world_rename" { alert.addTextField { $0.text=self.title(row) } }
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self,weak alert] _ in
            let name=op=="world_rename" ? alert?.textFields?.first?.text : nil
            Task { @MainActor [weak self] in
                let auth=LAContext()
                var error:NSError?
                guard auth.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                    (try? await auth.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text(key)))==true,
                    let self,self.canRun,self.generation==generation,self.deviceID==deviceID,self.listing?.revision==listing.revision,self.listing?.busy==false else { return }
                self.sendMaintenance(op,target:row.id,name:name,revision:listing.revision,generation:generation)
            }
        })
        present(alert,animated:true)
    }
    private func confirmBackground(_ row:NOWorlds.Entry,policy:String) {
        guard canRun,let listing,!listing.busy,let generation,let deviceID,row.id != listing.activeWorldId else { return }
        let key="worlds.background.action."+policy
        let alert=UIAlertController(title:NOL10n.text(key),message:NOL10n.text("worlds.background.hint"),preferredStyle:.alert)
        alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
        alert.addAction(UIAlertAction(title:NOL10n.text("binding.confirm"),style:.default) { [weak self] _ in
            Task { @MainActor [weak self] in
                let auth=LAContext()
                var error:NSError?
                guard auth.canEvaluatePolicy(.deviceOwnerAuthentication,error:&error),
                      (try? await auth.evaluatePolicy(.deviceOwnerAuthentication,localizedReason:NOL10n.text(key)))==true,
                      let self,self.canRun,self.generation==generation,self.deviceID==deviceID,self.listing?.revision==listing.revision,self.listing?.busy==false else { return }
                self.sendBackground(row.id,policy:policy,revision:listing.revision,generation:generation)
            }
        })
        present(alert,animated:true)
    }
    private func sendBackground(_ target:String,policy:String,revision:Int,generation:UUID) {
        guard canRun else { return }
        let request=UUID(),id=UUID(),session=deviceSession
        inFlight=id;draw()
        Task { [weak self] in
            guard let self else { return }
            defer { if self.inFlight==id { self.inFlight=nil;self.draw() } }
            do {
                let command=NOWorlds.Command.background(target,policy:policy,request:request,revision:revision)
                let result=try await session.queryScene(.world(command),generation:generation)
                let value=try NODeviceDecoder.decode(NOWorlds.Listing.self,from:result.bytes)
                try value.validate()
                guard self.inFlight==id,session.snapshot.connectionGeneration==generation else { return }
                guard value.lastMaintenance?.requestId==request,value.lastMaintenance?.worldId==target,value.lastMaintenance?.policy==policy,
                      value.worlds.first(where:{$0.id==target})?.backgroundV1?.policy==policy else { throw NOSceneFailure.uncertain }
                self.apply(value)
                self.message.text=NOL10n.text("worlds.background.saved")
            } catch {
                guard self.inFlight==id else { return }
                self.listing=nil;self.message.text=NOL10n.text("worlds.uncertain")
            }
        }
    }
    private func sendMaintenance(_ op:String,target:String,name:String?,revision:Int,generation:UUID) {
        guard canRun else { return }
        if op=="world_rename",name.map(NOWorlds.validName) != true {
            message.text=NOL10n.text("worlds.invalidName"); return
        }
        let request=UUID(),id=UUID(),session=deviceSession
        inFlight=id;draw()
        Task { [weak self] in
            guard let self else { return }
            defer { if self.inFlight==id { self.inFlight=nil;self.draw() } }
            do {
                let command=NOWorlds.Command.maintain(op,target:target,name:name,request:request,revision:revision)
                let result=try await session.queryScene(.world(command),generation:generation)
                let value=try NODeviceDecoder.decode(NOWorlds.Listing.self,from:result.bytes)
                try value.validate()
                guard self.inFlight==id,session.snapshot.connectionGeneration==generation else { return }
                guard value.lastMaintenance?.requestId==request else { throw NOSceneFailure.uncertain }
                self.apply(value)
            } catch {
                guard self.inFlight==id else { return }
                self.listing=nil; self.message.text=NOL10n.text("worlds.uncertain")
            }
        }
    }
    private func send(_ target:String,revision:Int,generation:UUID) {
        guard canRun,let key else { return }
        let request=UUID(),id=UUID(),session=deviceSession
        UserDefaults.standard.set(request.uuidString.lowercased(),forKey:key)
        inFlight=id;listing=nil;message.text=NOL10n.text("worlds.transition");draw()
        Task { [weak self] in
            guard let self else { return }
            defer { if self.inFlight==id { self.inFlight=nil;self.draw() } }
            do {
                let result=try await session.queryScene(.world(.switchTo(target,request:request,revision:revision)),generation:generation)
                let value=try NODeviceDecoder.decode(NOWorlds.Listing.self,from:result.bytes)
                try value.validate()
                guard self.inFlight==id,session.snapshot.connectionGeneration==generation else { return }
                guard value.pending?.requestId==request || value.last?.command.requestId==request else { throw NOSceneFailure.uncertain }
                self.apply(value)
            } catch {
                guard self.inFlight==id else { return }
                self.message.text=NOL10n.text("worlds.uncertain")
            }
        }
    }
}
