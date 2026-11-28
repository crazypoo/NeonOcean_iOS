import SpriteKit
import UIKit

/// Logical 320x340 box, aspect-fit across screens. No animation-only food credit.
/// Top opening: a particle must physically cross the exit plane within the aperture.
@MainActor
final class NOFeedingScene: SKScene {
    private let left: CGFloat = 38
    private let right: CGFloat = 282
    private let bottom: CGFloat = 40
    private let top: CGFloat = 260
    private let apertureLeft: CGFloat = 115
    private let apertureRight: CGFloat = 205
    private let exitY: CGFloat = 282
    private var particles: [SKShapeNode] = []
    private var previousPosition: [ObjectIdentifier: CGPoint] = [:]
    private var enabled = false
    var onExit: (@MainActor (Int) -> Bool)?

    override init() {
        super.init(size: CGSize(width: 320, height: 340))
        scaleMode = .aspectFit
        backgroundColor = UIColor(red: 0.035, green: 0.075, blue: 0.12, alpha: 1)
        physicsWorld.gravity = .zero
        buildBox()
    }

    required init?(coder: NSCoder) { nil }

    private func wall(_ a: CGPoint, _ b: CGPoint) {
        let node = SKShapeNode()
        let path = CGMutablePath(); path.move(to: a); path.addLine(to: b)
        node.path = path
        node.strokeColor = UIColor(red: 0.35, green: 0.91, blue: 0.83, alpha: 1)
        node.lineWidth = 4
        node.physicsBody = SKPhysicsBody(edgeFrom: a, to: b)
        node.physicsBody?.friction = 0.25
        addChild(node)
    }
    private func buildBox() {
        wall(.init(x:left,y:bottom), .init(x:right,y:bottom))
        wall(.init(x:left,y:bottom), .init(x:left,y:top))
        wall(.init(x:right,y:bottom), .init(x:right,y:top))
        wall(.init(x:left,y:top), .init(x:apertureLeft,y:top))
        wall(.init(x:apertureRight,y:top), .init(x:right,y:top))
        wall(.init(x:apertureLeft,y:top), .init(x:apertureLeft,y:exitY))
        wall(.init(x:apertureRight,y:top), .init(x:apertureRight,y:exitY))
        let arrow = SKLabelNode(text: "↑")
        arrow.fontName = "HelveticaNeue-Bold"
        arrow.fontSize = 27
        arrow.fontColor = .systemTeal
        arrow.position = .init(x:160,y:300)
        addChild(arrow)
    }

    func fill(food: NOFeedingV1.Food) {
        freeze()
        particles.forEach { $0.removeFromParent() }
        particles.removeAll()
        previousPosition.removeAll()
        let colors: [UIColor] = [.systemYellow,.systemPink,.systemOrange,.systemRed,.systemGreen]
        for index in 0..<NOFeedingLedger.charge {
            let radius: CGFloat = food == .plankton ? 4 : 6
            let grain = SKShapeNode(circleOfRadius: radius)
            grain.fillColor = colors[Int(food.rawValue)]
            grain.strokeColor = .clear
            grain.position = .init(x: 58 + CGFloat(index % 10) * 22, y: 55 + CGFloat(index / 10) * 22)
            let body = SKPhysicsBody(circleOfRadius: radius)
            body.isDynamic = false
            body.restitution = 0.22
            body.friction = 0.35
            body.linearDamping = 0.65
            body.usesPreciseCollisionDetection = true
            grain.physicsBody = body
            particles.append(grain)
            previousPosition[ObjectIdentifier(grain)] = grain.position
            addChild(grain)
        }
    }

    func enable() {
        guard !enabled else { return }
        enabled = true
        for particle in particles { particle.physicsBody?.isDynamic = true }
    }

    func freeze() {
        enabled = false
        physicsWorld.gravity = .zero
        for particle in particles {
            particle.physicsBody?.velocity = .zero
            particle.physicsBody?.angularVelocity = 0
            particle.physicsBody?.isDynamic = false
        }
    }

    func apply(_ input: NOFeedingMotionInput) {
        guard enabled else { return }
        // Shake accelerates the virtual box, so particle inertia acts opposite to it.
        physicsWorld.gravity = CGVector(dx: (input.gx - input.ax * 0.65) * 9.8,
                                        dy: (input.gy - input.ay * 0.65) * 9.8)
    }

    override func didSimulatePhysics() {
        guard enabled else { return }
        var escaped: [(SKShapeNode, Int)] = []
        for particle in particles {
            let id = ObjectIdentifier(particle)
            let p = particle.position
            let before = previousPosition[id] ?? p
            previousPosition[id] = p
            if let x = NOFeedingExitGate.normalizedX(fromX: Double(before.x), fromY: Double(before.y),
                                                     toX: Double(p.x), toY: Double(p.y),
                                                     exitY: Double(exitY), left: Double(apertureLeft), right: Double(apertureRight)) {
                escaped.append((particle, x))
            } else if p.x < left - 15 || p.x > right + 15 || p.y < bottom - 15 || p.y > exitY + 30 {
                // Numerical tunneling must not generate food. Recover into the box without credit.
                particle.position = .init(x:160,y:bottom + 18)
                particle.physicsBody?.velocity = .zero
                previousPosition[id] = particle.position
            }
        }
        // Credit and remove synchronously; a rejected exit is restored without credit.
        for (particle,x) in escaped {
            guard onExit?(x) == true else {
                particle.position = .init(x:160,y:top - 12)
                previousPosition[ObjectIdentifier(particle)] = particle.position
                freeze()
                continue
            }
            particle.removeFromParent()
            previousPosition.removeValue(forKey: ObjectIdentifier(particle))
            particles.removeAll { $0 === particle }
        }
    }
}
