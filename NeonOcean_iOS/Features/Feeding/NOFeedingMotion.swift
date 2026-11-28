import UIKit
import PooToolsMotion

/// SpriteKit coordinates: x right, y up. CoreMotion gravity is in device axes,
/// not screen axes; user acceleration provides bounded shake impulse.
nonisolated struct NOFeedingMotionInput: Sendable {
    let gx: Double
    let gy: Double
    let ax: Double
    let ay: Double
    let telemetry: NOFeedingV1.Telemetry
}
@MainActor
enum NOFeedingMotion {
    static func map(_ sample: PTDeviceMotionSample, orientation: UIInterfaceOrientation) -> NOFeedingMotionInput? {
        func orient(_ x: Double, _ y: Double) -> (Double, Double) {
            switch orientation {
            case .landscapeLeft: (-y, x)
            case .landscapeRight: (y, -x)
            case .portraitUpsideDown: (-x, -y)
            default: (x,y)
            }
        }
        let (gx, gy) = orient(sample.gravity.x, sample.gravity.y)
        let (ax, ay) = orient(sample.userAcceleration.x, sample.userAcceleration.y)
        let gz = sample.gravity.z, az = sample.userAcceleration.z
        guard [gx,gy,gz,ax,ay,az].allSatisfy(\.isFinite) else { return nil }
        let g = hypot(hypot(gx, gy), gz)
        guard g > 0.1 else { return nil }
        let tilt = Int((acos(max(-1,min(1,-gy/g))) * 180 / .pi).rounded())
        let shake = Int(min(100,hypot(hypot(ax,ay),az)*50).rounded())
        return .init(gx: max(-1,min(1,gx)), gy: max(-1,min(1,gy)),
                     ax: max(-2,min(2,ax)), ay: max(-2,min(2,ay)),
                     telemetry: .init(x: 500, tilt: tilt, shake: shake))
    }
}
