import UIKit

@MainActor
enum NOLifePresentation {
    static func behavior(_ raw: String) -> String {
        let key = "life.behavior." + raw
        let name = NOL10n.text(key)
        return name == key ? raw : name
    }
    static func species(_ id: String) -> String {
        if id.hasPrefix("fish_"),let alias = NOChildLibrary.alias(id) { return alias }
        let key = "life.species." + id
        let name = NOL10n.text(key)
        return name == key ? id : name
    }
    static func term(_ domain: String, _ value: String) -> String {
        let key = "life." + domain + "." + value
        let name = NOL10n.text(key)
        return name == key ? value : name
    }
    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
    // Event timestamps are ecology-clock seconds; individual ages are biological seconds.
    static func age(_ value: Double) -> String { number(value) + " " + NOL10n.text("life.simSeconds") }
    static func biologicalAge(_ value: Double) -> String {
        guard value.isFinite,value >= 0 else { return "—" }
        let units: [(Double,String)] = [(31_557_600,"years"),(2_629_800,"months"),(86_400,"days"),(3_600,"hours"),(60,"minutes"),(1,"seconds")]
        let unit = units.first { value >= $0.0 } ?? units[units.count-1]
        return number(value/unit.0) + " " + NOL10n.text("life.ageUnit." + unit.1)
    }
    static func yes(_ value: Bool) -> String { NOL10n.text(value ? "life.yes" : "life.no") }
    static func error(_ error: Error) -> String {
        if let e = error as? NOLifeFailure {
            switch e {
            case .busy: return "device.error.busy"
            case .disconnected: return "device.error.interrupted"
            case .unsupported: return "device.error.unsupported"
            case .snapshotChanged: return "life.snapshotChanged"
            case .invalid: return "device.error.protocol"
            }
        }
        if let e = error as? NOTransactionV1.Failure {
            switch e {
            case .rejected(.busy), .queueFull: return "device.error.busy"
            case .rejected(.invalid), .unsupported: return "device.error.unsupported"
            case .rejected(.io): return "device.error.io"
            case .timedOut, .disconnected: return "device.error.interrupted"
            default: return "device.error.protocol"
            }
        }
        return "device.error.interrupted"
    }
    static func field(_ key: String, _ value: String) -> UILabel {
        NOComponents.label(NOL10n.text(key) + ": " + value, secondary: true)
    }
    static func stamp(_ value: NOLifeStamp) -> String {
        let time = Date(timeIntervalSince1970: value.savedAt)
        let age = Date.now.timeIntervalSince(time)
        let freshness = age < -5 ? "device.freshness.clockMismatch" : age > 30 ? "device.freshness.stale" : "device.freshness.recent"
        return NOL10n.text("device.snapshotID") + ": \(value.id)\n" +
            NOL10n.text("device.savedAt") + ": " + time.formatted(date: .abbreviated, time: .standard) + "\n" +
            NOL10n.text(freshness) + (value.recovered ? "\n" + NOL10n.text("device.recovered") : "")
    }
    static func genome(_ value: NOLifeGenome) -> UIView {
        NOComponents.card([
            NOComponents.label(NOL10n.text("life.genome"), style: .headline),
            field("life.hue", number(value.hue)), field("life.size", number(value.size)),
            field("life.speed", number(value.speed)), field("life.boldness", number(value.boldness)),
            field("life.mutated", yes(value.mutated)),
            NOComponents.label(NOL10n.text("life.simulation"), secondary: true)
        ])
    }
    static func clear(_ stack: UIStackView) {
        for child in stack.arrangedSubviews { stack.removeArrangedSubview(child); child.removeFromSuperview() }
    }
}


/// One shared renderer for creator preview, individual thumbnails and detail animation.
/// All drawings use Godot-exported coordinates; never fetch executable geometry.
@MainActor
enum NONeonPreview {
    static func tint(_ hex: String) -> UIColor {
        let rgb = UInt32(hex.dropFirst(),radix:16) ?? 0
        return UIColor(red:CGFloat((rgb >> 16)&255)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
    }
    private static let poses: NOSharedPoseCatalog? = {
        guard let url = Bundle.main.url(forResource:"creature_poses_v2",withExtension:"json"),
              let data = try? Data(contentsOf:url),data.count <= 2_000_000,
              let value = try? JSONDecoder().decode(NOSharedPoseCatalog.self,from:data),
              (try? value.validate()) != nil else { return nil }
        return value
    }()
    private static let catalog: NOSpeciesVisualCatalog? = {
        guard let url = Bundle.main.url(forResource:"species_visual_v2",withExtension:"json"),
              let data = try? Data(contentsOf:url),data.count <= 128_000,
              let value = try? JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:data),
              (try? value.validate()) != nil else { return nil }
        return value
    }()
    private static let thumbnails: NSCache<NSString,UIImage> = {
        let cache = NSCache<NSString,UIImage>()
        cache.countLimit = 160
        cache.totalCostLimit = 12*1024*1024
        return cache
    }()
    static func resolve(species: String,visual: NOCreatureVisual?) -> NOCreatureVisual? {
        if let visual,(try? visual.validate()) != nil { return visual }
        return catalog?.species[species]?.visual
    }
    static func hasShape(_ shape: String) -> Bool { poses?.shapes[shape] != nil }
    private static func stroke(_ points: [CGPoint],width: CGFloat,color: UIColor) {
        guard let first = points.first,points.count > 1 else { return }
        let p = UIBezierPath(); p.move(to:first)
        for point in points.dropFirst() { p.addLine(to:point) }
        p.lineCapStyle = .round; p.lineJoinStyle = .round
        let layers: [(CGFloat,CGFloat)] = [(3.8,0.10),(2.0,0.24),(1.0,1.0)]
        for (factor,alpha) in layers {
            color.withAlphaComponent(alpha).setStroke()
            p.lineWidth = width*factor; p.stroke()
        }
    }
    static func draw(_ shape: String, phase: Double, body: UIColor, accent: UIColor?, fin: UIColor?, pattern: Int) {
        guard phase.isFinite,let frames = poses?.shapes[shape],frames.count==12 else { return }
        let index = Int((phase.truncatingRemainder(dividingBy:2*Double.pi)/(2*Double.pi)*12).rounded())
        let frame = frames[(index+12)%12]
        for s in frame {
            let color: UIColor
            switch s.layer {
            case "body": color = body
            case "stripe": color = tint("#F4EDFF")
            case "fin": guard let fin else { continue }; color = fin
            case "stripes": guard pattern==1,let accent else { continue }; color = accent
            case "spots": guard pattern==2,let accent else { continue }; color = accent
            default: continue
            }
            stroke(s.points.map { CGPoint(x:$0[0],y:$0[1]) },width:CGFloat(s.width),color:color)
        }
        // Same generic marks as the Pi's vector fallback for advanced pack shapes.
        let authored = ["fish","shark","whale","dolphin","jelly","turtle","clownfish"]
        if !authored.contains(shape),let accent {
            let extent: CGPoint = ["orca","humpback","sperm","pilot"].contains(shape) ? CGPoint(x:38,y:14) : CGPoint(x:24,y:12)
            for i in [-1,0,1] {
                if pattern == 1 {
                    let x = CGFloat(i)*extent.x*0.55
                    stroke([.init(x:x,y:-extent.y),.init(x:x+3,y:0),.init(x:x,y:extent.y)],width:2,color:accent)
                } else if pattern == 2 {
                    let center = CGPoint(x:CGFloat(i)*extent.x*0.65,y:4*CGFloat(i%2))
                    let points = (0...22).map { j in
                        let a = Double(j)*2*Double.pi/22
                        return CGPoint(x:center.x+3*CGFloat(cos(a)),y:center.y+3*CGFloat(sin(a)))
                    }
                    stroke(points,width:1.8,color:accent)
                }
            }
            if shape=="orca",let fin {
                stroke([.init(x:-13,y:20),.init(x:-32,y:36),.init(x:-44,y:26),.init(x:-32,y:17)],width:2.6,color:fin)
            }
        }
    }
    private static func image(_ visual: NOCreatureVisual,size: CGSize,frame: Int,thumbnail: Bool) -> UIImage? {
        guard hasShape(visual.shape) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        return UIGraphicsImageRenderer(size:size,format:format).image { context in
            tint("#031D35").setFill()
            UIBezierPath(roundedRect:CGRect(origin:.zero,size:size),cornerRadius:thumbnail ? 10 : 16).fill()
            let ctx = context.cgContext
            ctx.translateBy(x:size.width/2,y:size.height/2)
            // Fit each species into the card; growth is relative to its own adult geometry.
            // Keep tiny juveniles legible in thumbnails. Not a cross-species size chart.
            let growth = max(thumbnail ? 0.55 : 0.24,min(1.0,visual.growth/1.4))
            let scale = min(size.width,size.height)/208*CGFloat(growth)
            ctx.scaleBy(x:scale,y:scale)
            let appearance = visual.appearance
            let pattern = appearance.map { $0.pattern=="stripes" ? 1 : ($0.pattern=="spots" ? 2 : 0) } ?? 0
            draw(visual.shape,phase:Double(frame)*2*Double.pi/12,body:tint(visual.color),
                 accent:appearance.map{tint($0.accent)},fin:appearance.map{tint($0.finColor)},pattern:pattern)
        }.withRenderingMode(.alwaysOriginal)
    }
    static func thumbnail(species: String,visual: NOCreatureVisual?) -> UIImage? {
        guard var value = resolve(species:species,visual:visual) else { return nil }
        // Quantize growth only for bounded thumbnail reuse.
        let bucket = (value.growth*20).rounded()/20
        value = .init(revision:value.revision,shape:value.shape,color:value.color,scale:value.scale,growth:bucket,appearance:value.appearance)
        let a = value.appearance
        let key = "\(value.shape)|\(value.color)|\(bucket)|\(a?.pattern ?? "")|\(a?.accent ?? "")|\(a?.finColor ?? "")" as NSString
        if let cached = thumbnails.object(forKey:key) { return cached }
        guard let rendered = image(value,size:CGSize(width:84,height:64),frame:0,thumbnail:true) else { return nil }
        thumbnails.setObject(rendered,forKey:key,cost:84*64*4*4)
        return rendered
    }
    static func detail(species: String,visual: NOCreatureVisual?) -> NOAnimatedCreatureImageView? {
        guard let value = resolve(species:species,visual:visual),
              let first = image(value,size:CGSize(width:300,height:170),frame:0,thumbnail:false) else { return nil }
        let view = NOAnimatedCreatureImageView(image:first)
        view.contentMode = .scaleAspectFit
        view.heightAnchor.constraint(equalToConstant:170).isActive = true
        view.isAccessibilityElement = false
        do {
            // Keep one bounded set of frames for this detail, so toggling Reduce
            // Motion can resume without rebuilding or fetching the individual.
            view.animationImages = [first] + (1..<12).compactMap { image(value,size:CGSize(width:300,height:170),frame:$0,thumbnail:false) }
            var rate = 7.0
            if ["whale","orca","turtle","humpback","sperm"].contains(value.shape) { rate = 2.4 }
            if ["shrimp","krill","pilot"].contains(value.shape) { rate = 12 }
            if ["squid","jelly","anemone"].contains(value.shape) { rate = 2 }
            if value.shape=="octopus" { rate = 3 }
            if value.shape=="seaweed" { rate = 1.2 }
            if ["crab","hermit"].contains(value.shape) { rate = 8 }
            view.animationDuration = 2*Double.pi/rate
        }
        return view
    }
}
@MainActor
final class NOAnimatedCreatureImageView: UIImageView {
    private var observing = false
    var previewEnabled = false
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if !observing {
            observing = true
            let center = NotificationCenter.default
            center.addObserver(self,selector:#selector(updateAnimation),name:UIApplication.didBecomeActiveNotification,object:nil)
            center.addObserver(self,selector:#selector(stopPreview),name:UIApplication.willResignActiveNotification,object:nil)
            center.addObserver(self,selector:#selector(updateAnimation),name:UIAccessibility.reduceMotionStatusDidChangeNotification,object:nil)
        }
        updateAnimation()
    }
    @objc func stopPreview() { stopAnimating() }
    @objc func updateAnimation() {
        if previewEnabled,window != nil,UIApplication.shared.applicationState == .active,
           !UIAccessibility.isReduceMotionEnabled,(animationImages?.count ?? 0)>1 {
            if !isAnimating { startAnimating() }
        } else { stopAnimating() }
    }
}
