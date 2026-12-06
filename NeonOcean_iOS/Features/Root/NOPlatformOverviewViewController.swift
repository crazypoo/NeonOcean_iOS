import UIKit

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
        super.viewWillAppear(animated)
        renderDevice(deviceSession.snapshot)
        load()
    }

    override func viewWillDisappear(_ animated:Bool) {
        visible=false
        task?.cancel();task=nil
        super.viewWillDisappear(animated)
    }

    override func renderDevice(_ snapshot:NODeviceSnapshot) {
        super.renderDevice(snapshot)
        if generation != snapshot.connectionGeneration { generation=snapshot.connectionGeneration;loaded=false }
        refresh.isEnabled=snapshot.canQueryLife && snapshot.phase == .ready && task == nil
        if visible && !loaded { load() }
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

    private func capability(_ value:String) -> Bool {
        deviceSession.snapshot.dashboard.info?.capabilities.contains(value) == true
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
        task=Task { [weak self] in
            guard let self else { return }
            var lines:[(String,[String],String)]=[]
            func append(_ title:String,_ values:[String],_ symbol:String) { lines.append((title,values,symbol)) }
            do {
                if self.capability("product_v1") {
                    let raw=try await session.queryLife(.productStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.ProductStatus.self,from:raw)
                    try value.validate()
                    let universe=value.worlds.universeV1
                    append(NOL10n.text("platform.product"),[
                        NOL10n.text("platform.worlds")+": "+String(value.worlds.worlds.count),
                        NOL10n.text("platform.activeWorld")+": "+NOPlanV3UI.world(value.worlds.activeWorldId),
                        universe.map { NOL10n.text("platform.universe")+": "+NOPlanV3UI.universeState($0.state)+" ("+String($0.progress)+"/5)" } ?? NOL10n.text("platform.universeUnavailable"),
                        NOL10n.text("platform.privacy")+": "+(value.privacy.valid ? NOL10n.text("platform.localOnly") : NOL10n.text("platform.privacyWarning"))
                    ],"shippingbox")
                }
                if self.capability("science_v1") {
                    let raw=try await session.queryLife(.scienceStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.ScienceStatus.self,from:raw)
                    guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    append(NOL10n.text("platform.science"),[
                        NOL10n.text("platform.sources")+": "+String(value.activeSources)+"/"+String(value.sources),
                        NOL10n.text("platform.evidence")+": "+String(value.evidence),
                        NOL10n.text("platform.candidates")+": "+NOL10n.text("platform.pending")+" "+String(value.pendingCandidates)+" / "+NOL10n.text("platform.approved")+" "+String(value.approvedCandidates),
                        NOL10n.text("platform.pack")+": "+NOPlanV3UI.value("sciencePackState", value.sciencePack.state)
                    ],"book.closed")
                }
                if self.capability("mesh_v1") {
                    let raw=try await session.queryLife(.meshStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.MeshStatus.self,from:raw)
                    guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    append(NOL10n.text("platform.mesh"),[
                        NOL10n.text("platform.meshMode")+": "+NOPlanV3UI.value("meshMode", value.mode),
                        NOL10n.text("platform.peers")+": "+String(value.peerCount)+" / "+String(value.observedPeerCount),
                        NOL10n.text("platform.content")+": "+String(value.contentCount),
                        NOL10n.text("platform.hardwareUpload")+": "+(value.hardwareDataUpload ? NOL10n.text("common.yes") : NOL10n.text("common.no"))
                    ],"point.3.connected.trianglepath.dotted")
                }
                if self.capability("intelligence_v1") {
                    let raw=try await session.queryLife(.intelligenceStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.IntelligenceStatus.self,from:raw)
                    guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    append(NOL10n.text("platform.intelligence"),[
                        NOL10n.text("platform.state")+": "+NOPlanV3UI.value("intelligenceState", value.state),
                        NOL10n.text("platform.residents")+": "+String(value.residentCount ?? 0),
                        NOL10n.text("platform.nativeOwner")+": "+NOPlanV3UI.value("nativeOwner", value.nativeOwner),
                        NOL10n.text("platform.ecologyWrites")+": "+(value.ecologyWrites ? NOL10n.text("common.yes") : NOL10n.text("common.no"))
                    ],"brain.head.profile")
                }
                if self.capability("notify_v1") {
                    let raw=try await session.queryLife(.notifyStatus,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.NotifyStatus.self,from:raw)
                    guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    append(NOL10n.text("platform.notifications"),[
                        NOL10n.text("platform.provider")+": "+NOPlanV3UI.value("notificationProvider", value.provider),
                        NOL10n.text("platform.subscriptions")+": "+String(value.enabledSubscriptions)+"/"+String(value.subscriptions),
                        NOL10n.text("platform.deliveries")+": "+NOL10n.text("platform.pending")+" "+String(value.deliveries.pending),
                        NOL10n.text("platform.credentials")+": "+(value.providerCredentialsOnNode ? NOL10n.text("common.yes") : NOL10n.text("common.no"))
                    ],"bell")
                }
                if self.capability("product_v1") {
                    let raw=try await session.queryLife(.productDiagnostics,generation:generation)
                    let value=try NODeviceDecoder.decode(NOPlanV3.Diagnostics.self,from:raw)
                    guard value.validate() else { throw NOPlanV3.Failure.invalid }
                    append(NOL10n.text("platform.diagnostics"),[
                        NOL10n.text("platform.scope")+": "+NOPlanV3UI.value("diagnosticScope", value.scope),
                        NOL10n.text("platform.performanceFields")+": "+String(value.performance.count),
                        NOL10n.text("platform.localOnly")+": "+(value.hardwareUpload || value.privateFilesUpload ? NOL10n.text("common.no") : NOL10n.text("common.yes"))
                    ],"waveform.path.ecg")
                }
            } catch {
                // A missing V3 capability is expected during staged rollout;
                // other cards already collected remain useful and visible.
            }
            guard !Task.isCancelled,self.visible,self.generation==generation,session.snapshot.connectionGeneration==generation else { return }
            self.clearCards()
            if lines.isEmpty {
                self.message.text=NOL10n.text("platform.unavailable")
            } else {
                self.message.text=NOL10n.text("platform.ready")
                for (title,details,symbol) in lines { self.card(title,details,symbol:symbol) }
                self.appendDetailActions()
                if self.capability("notify_v1"),let currentGeneration=self.generation {
                    let push=NOComponents.button(NOL10n.text("platform.registerNotifications"),symbol:"bell.badge") { [weak self] in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            let granted=await NOAppPushCenter.shared.requestAuthorization()
                            guard granted else {
                                NOComponents.alert(from:self,title:NOL10n.text("settings.notifications"),message:NOL10n.text("settings.notifications.denied"))
                                return
                            }
                            do {
                                _=try await self.deviceSession.registerPushSubscription(generation:currentGeneration)
                                NOComponents.alert(from:self,title:NOL10n.text("settings.notifications"),message:NOL10n.text("platform.notificationsRegistered"))
                                self.loaded=false
                                self.load()
                            } catch {
                                NOComponents.alert(from:self,title:NOL10n.text("settings.notifications"),message:NOL10n.text("platform.notificationsRegisterFailed"))
                            }
                        }
                    }
                    self.cards.addArrangedSubview(push)
                }
                let worlds=NOComponents.button(NOL10n.text("platform.openWorlds"),symbol:"globe") { [weak self] in
                    guard let self else { return }
                    self.navigationController?.pushViewController(NOWorldsViewController(deviceSession:self.deviceSession),animated:true)
                }
                self.cards.addArrangedSubview(worlds)
            }
            self.task=nil
            self.refresh.isEnabled=true
        }
    }

    private func appendDetailActions() {
        let actions = UIStackView()
        actions.axis = .vertical
        actions.spacing = 8
        if capability("science_knowledge_v1") {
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
