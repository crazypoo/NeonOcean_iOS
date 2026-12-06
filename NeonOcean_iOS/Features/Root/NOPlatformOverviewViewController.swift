import UIKit
@preconcurrency import UserNotifications

/// V3.2's phone-side control surface. It observes Pi-owned projections and
/// keeps all writes behind the existing explicit scene transactions.
@MainActor
final class NOPlatformOverviewViewController: NODeviceAwareViewController {
    private let cards=UIStackView()
    private let message=NOComponents.label("",secondary:true)
    private var task:Task<Void,Never>?
    private var generation:UUID?
    private var visible=false
    private var loaded=false
    private var pushSyncTask:Task<Void,Never>?
    private lazy var refresh=NOComponents.button(NOL10n.text("device.refresh"),symbol:"arrow.clockwise") { [weak self] in self?.load() }

    private var canRun:Bool {
        let snapshot=deviceSession.snapshot
        return visible && !loaded && snapshot.canQueryLife && snapshot.phase == .ready &&
            generation != nil && generation == snapshot.connectionGeneration
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("platform.title"))
        heading(NOL10n.text("platform.title"),detail:NOL10n.text("platform.hint"))
        addDeviceStatus()
        cards.axis = .vertical; cards.spacing = 12
        add(message);add(refresh);add(cards)
        renderDevice(deviceSession.snapshot)
    }

    override func viewWillAppear(_ animated:Bool) {
        visible=true
        loaded=false
        installPushObservers()
        super.viewWillAppear(animated)
        renderDevice(deviceSession.snapshot)
        load()
    }

    override func viewWillDisappear(_ animated:Bool) {
        visible=false
        task?.cancel();task=nil
        pushSyncTask?.cancel();pushSyncTask=nil
        removePushObservers()
        super.viewWillDisappear(animated)
    }

    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration { generation=snapshot.connectionGeneration;loaded=false }
        refresh.isEnabled=snapshot.canQueryLife && snapshot.phase == .ready && task == nil
        if visible && !loaded && task == nil { load() }
    }

    private func clearCards() {
        for view in cards.arrangedSubviews { cards.removeArrangedSubview(view);view.removeFromSuperview() }
    }

    private func card(_ title:String,_ details:[String],symbol:String) {
        let values:[UIView]=[NOComponents.label(title,style:.headline),
            NOComponents.label(details.joined(separator:"\n"),secondary:true)]
        let view=NOComponents.card(values)
        view.accessibilityLabel=title
        view.accessibilityValue=details.joined(separator:", ")
        cards.addArrangedSubview(view)
    }

    private func installPushObservers() {
        let center=NotificationCenter.default
        let names:[Notification.Name]=[
            NOAppPushCenter.tokenDidChangeNotification,
            NOAppPushCenter.authorizationDidChangeNotification
        ]
        for name in names { center.addObserver(self, selector:#selector(pushNotificationChanged(_:)), name:name, object:NOAppPushCenter.shared) }
    }

    private func removePushObservers() {
        let center=NotificationCenter.default
        let names:[Notification.Name]=[
            NOAppPushCenter.tokenDidChangeNotification,
            NOAppPushCenter.authorizationDidChangeNotification
        ]
        for name in names { center.removeObserver(self, name:name, object:NOAppPushCenter.shared) }
    }

    @objc private func pushNotificationChanged(_ notification: Notification) {
        guard visible else { return }
        loaded=false
        load()
    }

    private func capability(_ value:String) -> Bool {
        deviceSession.snapshot.dashboard.info?.capabilities.contains(value) == true
    }

    private func pushAuthorizationTitle(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .authorized: return NOL10n.text("platform.authorization.authorized")
        case .provisional: return NOL10n.text("platform.authorization.provisional")
        case .ephemeral: return NOL10n.text("platform.authorization.ephemeral")
        case .denied: return NOL10n.text("platform.authorization.denied")
        case .notDetermined: return NOL10n.text("platform.authorization.notDetermined")
        @unknown default: return NOL10n.text("platform.authorization.unknown")
        }
    }

    private func load() {
        guard visible,task == nil,deviceSession.snapshot.canQueryLife,
              deviceSession.snapshot.phase == .ready,let generation,
              generation == deviceSession.snapshot.connectionGeneration else {
            refresh.isEnabled=false
            return
        }
        loaded=true
        message.text=NOL10n.text("platform.loading")
        clearCards()
        let session=deviceSession
        task=Task { @MainActor [weak self] in
            guard let self else { return }
            var lines:[(String,[String],String)]=[]
            var failed=0
            @MainActor func read(_ work:() async throws -> (String,[String],String)) async {
                do {
                    let item=try await work()
                    lines.append(item)
                    guard !Task.isCancelled,self.visible,self.generation==generation,session.snapshot.connectionGeneration==generation else { return }
                    self.card(item.0,item.1,symbol:item.2)
                    self.message.text=NOL10n.text("platform.ready")
                } catch {
                    failed += 1
                }
            }
            if self.capability("product_v1") {
                await read {
                    let raw=try await session.queryLife(.productStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.ProductStatus.self,from:raw); try value.validate()
                    let universe=value.worlds.universeV1
                    return (NOL10n.text("platform.product"),[
                        NOL10n.text("platform.worlds")+": "+String(value.worlds.worlds.count),
                        NOL10n.text("platform.activeWorld")+": "+NOPlanV3UI.world(value.worlds.activeWorldId),
                        universe.map { NOL10n.text("platform.universe")+": "+NOPlanV3UI.universeState($0.state)+" ("+String($0.progress)+"/5)" } ?? NOL10n.text("platform.universeUnavailable"),
                        NOL10n.text("platform.privacy")+": "+(value.privacy.valid ? NOL10n.text("platform.localOnly") : NOL10n.text("platform.privacyWarning"))
                    ],"shippingbox")
                }
            }
            if self.capability("science_v1") {
                await read {
                    let raw=try await session.queryLife(.scienceStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.ScienceStatus.self,from:raw); guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    return (NOL10n.text("platform.science"),[
                        NOL10n.text("platform.sources")+": "+String(value.activeSources)+"/"+String(value.sources),
                        NOL10n.text("platform.evidence")+": "+String(value.evidence),
                        NOL10n.text("platform.candidates")+": "+NOL10n.text("platform.pending")+" "+String(value.pendingCandidates)+" / "+NOL10n.text("platform.approved")+" "+String(value.approvedCandidates),
                        NOL10n.text("platform.pack")+": "+NOPlanV3UI.value("sciencePackState", value.sciencePack.state)
                    ],"book.closed")
                }
            }
            if self.capability("science_auto_v1") {
                await read {
                    let raw=try await session.queryLife(.scienceAutoStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.ScienceAutoStatus.self,from:raw); guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    return (NOL10n.text("science.auto.title"),[
                        NOL10n.text("science.auto.state")+": "+(value.paused ? NOL10n.text("science.auto.paused") : NOL10n.text("science.auto.active")),
                        NOL10n.text("science.auto.sources")+": "+String(value.registeredSources)+"/"+String(value.configuredSources)+" · "+NOL10n.text("science.auto.healthy")+" "+String(value.healthySources),
                        NOL10n.text("science.auto.records")+": "+String(value.eligibleRecords)+" · "+NOL10n.text("science.auto.quarantined")+" "+String(value.quarantinedRecords),
                        NOL10n.text("science.auto.revisions")+": "+String(value.knowledgeRevisions),
                        NOL10n.text("science.auto.candidates")+": "+String(value.candidateCount)+" · "+NOL10n.text("science.auto.activeCandidates")+" "+String(value.activeCandidates),
                        NOL10n.text("science.auto.lastFetch")+": "+(value.lastFetchSuccess.map(NOPlanV3UI.date) ?? "—"),
                        NOL10n.text("science.auto.syncState")+": "+NOPlanV3UI.scienceAutoValue("syncState",value.syncState)
                    ],"sparkles")
                }
            }
            if self.capability("mesh_v1") {
                await read {
                    let raw=try await session.queryLife(.meshStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.MeshStatus.self,from:raw); guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    return (NOL10n.text("platform.mesh"),[
                        NOL10n.text("platform.meshMode")+": "+NOPlanV3UI.value("meshMode", value.mode),
                        NOL10n.text("platform.peers")+": "+String(value.peerCount)+" / "+String(value.observedPeerCount),
                        NOL10n.text("platform.content")+": "+String(value.contentCount),
                        NOL10n.text("platform.hardwareUpload")+": "+(value.hardwareDataUpload ? NOL10n.text("common.yes") : NOL10n.text("common.no"))
                    ],"point.3.connected.trianglepath.dotted")
                }
            }
            if self.capability("intelligence_v1") {
                await read {
                    let raw=try await session.queryLife(.intelligenceStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.IntelligenceStatus.self,from:raw); guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    return (NOL10n.text("platform.intelligence"),[
                        NOL10n.text("platform.state")+": "+NOPlanV3UI.value("intelligenceState", value.state),
                        NOL10n.text("platform.residents")+": "+String(value.residentCount ?? 0),
                        NOL10n.text("platform.nativeOwner")+": "+NOPlanV3UI.value("nativeOwner", value.nativeOwner),
                        NOL10n.text("platform.ecologyWrites")+": "+(value.ecologyWrites ? NOL10n.text("common.yes") : NOL10n.text("common.no"))
                    ],"brain.head.profile")
                }
            }
            if self.capability("notify_v1") {
                await read {
                    let raw=try await session.queryLife(.notifyStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.NotifyStatus.self,from:raw); guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    return (NOL10n.text("platform.notifications"),[
                        NOL10n.text("platform.provider")+": "+NOPlanV3UI.value("notificationProvider", value.provider),
                        NOL10n.text("platform.subscriptions")+": "+String(value.enabledSubscriptions)+"/"+String(value.subscriptions),
                        NOL10n.text("platform.deliveries")+": "+NOL10n.text("platform.pending")+" "+String(value.deliveries.pending),
                        NOL10n.text("platform.credentials")+": "+(value.providerCredentialsOnNode ? NOL10n.text("common.yes") : NOL10n.text("common.no")),
                        NOL10n.text("platform.authorization")+": "+self.pushAuthorizationTitle(NOAppPushCenter.shared.authorizationStatus),
                        NOL10n.text("platform.token")+": "+(NOAppPushCenter.shared.tokenDigest == nil ? NOL10n.text("platform.tokenMissing") : NOL10n.text("platform.tokenPresent")),
                        NOL10n.text("platform.localError")+": "+(NOAppPushCenter.shared.registrationError == nil ? NOL10n.text("platform.noLocalError") : NOL10n.text("platform.localErrorPresent"))
                    ],"bell")
                }
            }
            if self.capability("product_v1") {
                await read {
                    let raw=try await session.queryLife(.productDiagnostics,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.Diagnostics.self,from:raw); guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    return (NOL10n.text("platform.diagnostics"),[
                        NOL10n.text("platform.scope")+": "+NOPlanV3UI.value("diagnosticScope", value.scope),
                        NOL10n.text("platform.performanceFields")+": "+String(value.performance.count),
                        NOL10n.text("platform.localOnly")+": "+(value.hardwareUpload || value.privateFilesUpload ? NOL10n.text("common.no") : NOL10n.text("common.yes"))
                    ],"waveform.path.ecg")
                }
            }
            guard !Task.isCancelled,self.visible,self.generation==generation,session.snapshot.connectionGeneration==generation else {
                self.task=nil
                return
            }
            if lines.isEmpty {
                self.message.text=NOL10n.text("platform.unavailable")
            } else {
                self.message.text=failed == 0 ? NOL10n.text("platform.ready") : NOL10n.text("platform.partial")
                self.appendDetailActions()
                if self.capability("notify_v1"),let currentGeneration=self.generation { self.appendPushAction(generation:currentGeneration) }
                let worlds=NOComponents.button(NOL10n.text("platform.openWorlds"),symbol:"globe") { [weak self] in
                    guard let self else { return }
                    self.navigationController?.pushViewController(NOWorldsViewController(deviceSession:self.deviceSession),animated:true)
                }
                self.cards.addArrangedSubview(worlds)
            }
            self.task=nil
            self.refresh.isEnabled=true
            if self.capability("notify_v1"),let currentGeneration=self.generation { self.syncPushIfNeeded(generation:currentGeneration) }
        }
    }

    private func appendPushAction(generation:UUID) {
        let push=NOComponents.button(NOL10n.text("platform.registerNotifications"),symbol:"bell.badge") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let granted=await NOAppPushCenter.shared.requestAuthorization()
                guard granted else {
                    NOComponents.alert(from:self,title:NOL10n.text("settings.notifications"),message:NOL10n.text("settings.notifications.denied"))
                    return
                }
                do {
                    _=try await self.deviceSession.registerPushSubscription(generation:generation)
                    self.rememberPushSync()
                    NOComponents.alert(from:self,title:NOL10n.text("settings.notifications"),message:NOL10n.text("platform.notificationsRegistered"))
                    self.loaded=false; self.load()
                } catch {
                    NOComponents.alert(from:self,title:NOL10n.text("settings.notifications"),message:NOL10n.text("platform.notificationsRegisterFailed"))
                }
            }
        }
        cards.addArrangedSubview(push)
    }

    private func pushSyncKey() -> String? {
        guard let device=deviceSession.snapshot.details?.stableID,
              let world=deviceSession.snapshot.dashboard.status?.world else { return nil }
        return "neonocean.push.lastRegistered.v1."+device.uuidString.lowercased()+"."+world.id+"."+String(world.epoch)
    }

    private func rememberPushSync() {
        guard let key=pushSyncKey(),let digest=NOAppPushCenter.shared.tokenDigest else { return }
        UserDefaults.standard.set(digest,forKey:key)
    }

    private func syncPushIfNeeded(generation:UUID) {
        guard pushSyncTask == nil,
              NOAppPushCenter.shared.authorizationStatus == .authorized || NOAppPushCenter.shared.authorizationStatus == .provisional,
              let digest=NOAppPushCenter.shared.tokenDigest,
              let key=pushSyncKey(),UserDefaults.standard.string(forKey:key) != digest else { return }
        let session=deviceSession
        pushSyncTask=Task { @MainActor [weak self] in
            defer { self?.pushSyncTask=nil }
            do {
                _=try await session.registerPushSubscription(generation:generation)
                guard let self,self.visible,self.generation==generation else { return }
                self.rememberPushSync()
            } catch {
                // A token refresh must not block the platform screen. The next
                // foreground/reconnect event retries the redacted reconciliation.
            }
        }
    }

    private func appendDetailActions() {
        let actions = UIStackView()
        actions.axis = .vertical
        actions.spacing = 8
        if capability("science_knowledge_v1") || capability("science_auto_v1") {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("platform.openScience"), symbol: "book.closed") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOScienceKnowledgeViewController(deviceSession: self.deviceSession), animated: true)
            })
        }
        if capability("mesh_v1") {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("platform.openMesh"), symbol: "point.3.connected.trianglepath.dotted") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOMeshViewController(deviceSession: self.deviceSession), animated: true)
            })
        }
        if capability("intelligence_v1") {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("platform.openIntelligence"), symbol: "brain.head.profile") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOIntelligenceViewController(deviceSession: self.deviceSession), animated: true)
            })
        }
        if capability("product_backup_v1") {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("platform.openBackup"), symbol: "archivebox") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOBackupManifestViewController(deviceSession: self.deviceSession), animated: true)
            })
        }
        if capability("product_v1") {
            actions.addArrangedSubview(NOComponents.button(NOL10n.text("platform.openExperiment"), symbol: "flask") { [weak self] in
                guard let self else { return }
                self.navigationController?.pushViewController(NOExperimentPreviewViewController(deviceSession: self.deviceSession), animated: true)
            })
        }
        if !actions.arrangedSubviews.isEmpty { cards.addArrangedSubview(actions) }
    }
}
