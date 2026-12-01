import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOGraphicsV1Tests: XCTestCase {
    private let settings = NOGraphicsV1.Settings(quality:.high,atlas:true,dynamic:true,resolution:.r540)
    private func sample(_ revision: UInt32 = 1,applied: Bool = true) -> Data {
        var bytes: [UInt8] = [1,3,3,2]
        NOTransactionV1.append32(revision,to:&bytes)
        bytes += [1,1,3,2,applied ? 1 : 0,0x40,0x03,200,0,0]
        return Data(bytes)
    }
    func testGoldenSet() throws {
        XCTAssertEqual(try NOGraphicsV1.encode(settings,revision:0),Data([1,1,3,3,2,0,0,0,0]))
        XCTAssertEqual(try NOGraphicsV1.encode(settings,revision:0x12345678),Data([1,1,3,3,2,0x78,0x56,0x34,0x12]))
        XCTAssertThrowsError(try NOGraphicsV1.encode(settings,revision:.max))
    }
    func testThermalEffectiveStatus() throws {
        let status = try NOGraphicsV1.decode(sample())
        XCTAssertEqual(status.requested,settings)
        XCTAssertEqual(status.revision,1)
        XCTAssertEqual(status.actualQuality,.low)
        XCTAssertTrue(status.actualAtlas)
        XCTAssertFalse(status.actualDynamic)
        XCTAssertEqual(status.effectiveDimensions,"480 × 270")
        XCTAssertEqual(status.thermalLevel,2)
        XCTAssertEqual(status.temperatureC,83.2)
        XCTAssertEqual(status.fps,20)
        XCTAssertTrue(status.confirmedApplied)
        XCTAssertEqual(NOGraphicsV1.readBack(status,settings:settings,baseRevision:0),.applied(status))
    }
    func testReadbackRevisionAndSettings() throws {
        let pending = try NOGraphicsV1.decode(sample(1,applied:false))
        XCTAssertEqual(NOGraphicsV1.readBack(pending,settings:settings,baseRevision:0),.persisted(pending))
        XCTAssertEqual(NOGraphicsV1.readBack(pending,settings:settings,baseRevision:1),.uncertain(pending))
        XCTAssertEqual(NOGraphicsV1.readBack(pending,settings:settings,baseRevision:2),.conflict(pending))
        var other = settings; other.atlas = false
        XCTAssertEqual(NOGraphicsV1.readBack(pending,settings:other,baseRevision:0),.conflict(pending))
    }
    func testStaleHeartbeatAndSignedTemperature() throws {
        var bytes = Array(sample())
        bytes[8] = 255; bytes[9] = 0; bytes[10] = 255; bytes[11] = 0; bytes[12] = 0
        bytes[13] = 0; bytes[14] = 128; bytes[15] = 0; bytes[16] = 0
        let stale = try NOGraphicsV1.decode(Data(bytes))
        XCTAssertFalse(stale.hasEffectiveState); XCTAssertFalse(stale.confirmedApplied)
        XCTAssertNil(stale.actualQuality); XCTAssertNil(stale.temperatureC); XCTAssertNil(stale.effectiveDimensions)
        XCTAssertEqual(NOGraphicsV1.readBack(stale,settings:settings,baseRevision:0),.persisted(stale))
        bytes[13] = 0xf6; bytes[14] = 0xff
        XCTAssertEqual(try NOGraphicsV1.decode(Data(bytes)).temperatureC,-1)
    }
    func testInvalidStatusFrames() {
        let bytes = Array(sample())
        XCTAssertThrowsError(try NOGraphicsV1.decode(Data(bytes.dropLast())))
        for (index,value): (Int,UInt8) in [(0,2),(1,4),(2,4),(3,4),(8,0),(8,4),(9,4),(10,2),(10,9),(11,3),(12,2),(17,1)] {
            var bad = bytes; bad[index] = value
            XCTAssertThrowsError(try NOGraphicsV1.decode(Data(bad)),"index \(index)")
        }
    }
    func testResolutionMappingAndCapability() throws {
        XCTAssertEqual(NOGraphicsV1.Resolution.allCases.map(\.dimensions),["480 × 270","640 × 360","960 × 540","1280 × 720"])
        XCTAssertEqual(NOGraphicsV1.dimensions(5),"800 × 450")
        XCTAssertEqual(NOGraphicsV1.dimensions(7),"1120 × 630")
        XCTAssertEqual(NOProtocolV1.Capabilities.graphics.rawValue,64)
        XCTAssertTrue(try NOProtocolV1.decodeInfo(Data([1,127])).contains(.graphics))
    }
}

nonisolated final class NODisplayV2Tests: XCTestCase {
    func testGoldenFrameAndPendingStatus() throws {
        let baseline=try NODisplayV2.decode(Data([2,0,0,0,0x78,0x56,0x34,0x12,255,255]))
        XCTAssertEqual(try NODisplayV2.encode(aspect:1,orientation:2,baseline:baseline),Data([2,1,1,2,0x78,0x56,0x34,0x12]))
        let pending=try NODisplayV2.decode(Data([2,1,2,1,0x79,0x56,0x34,0x12,0,0]))
        XCTAssertTrue(pending.pending)
        XCTAssertFalse(pending.applied)
        XCTAssertThrowsError(try NODisplayV2.encode(aspect:0,orientation:0,baseline:pending))
    }
    func testAppliedAndRollback() throws {
        let applied=try NODisplayV2.decode(Data([2,1,2,2,1,0,0,0,1,2]))
        XCTAssertTrue(applied.applied)
        let rollback=try NODisplayV2.decode(Data([2,0,0,0,2,0,0,0,1,2]))
        XCTAssertFalse(rollback.applied)
        XCTAssertEqual(rollback.revision,2)
        XCTAssertThrowsError(try NODisplayV2.decode(Data([2,0,0,2,2,0,0,0,1,2])))
        XCTAssertThrowsError(try NODisplayV2.decode(Data([1,0,0,0,0,0,0,0,0,0])))
    }
}

extension NODisplayV2Tests {
    func testOutcomeRevisionFence() throws {
        let request=try NODisplayV2.request(Data([2,1,1,2,0,0,0,0]))
        XCTAssertEqual(NODisplayV2.outcome(try NODisplayV2.decode(Data([2,1,2,2,1,0,0,0,1,2])),request:request),.applied)
        XCTAssertEqual(NODisplayV2.outcome(try NODisplayV2.decode(Data([2,0,0,0,2,0,0,0,1,2])),request:request),.rolledBack)
        XCTAssertEqual(NODisplayV2.outcome(try NODisplayV2.decode(Data([2,1,2,1,1,0,0,0,0,0])),request:request),.pending)
        XCTAssertEqual(NODisplayV2.outcome(try NODisplayV2.decode(Data([2,1,2,2,3,0,0,0,1,2])),request:request),.conflict)
    }
}

nonisolated final class NORenderCeilingV2Tests: XCTestCase {
    func testGoldenFrame() throws {
        let baseline=try NORenderCeilingV2.decode(Data([2,0,0,0,0,0,0,0,0,0]))
        XCTAssertEqual(try NORenderCeilingV2.encode(width:800,baseline:baseline),Data([2,1,32,3,0,0,0,0]))
        XCTAssertEqual(NORenderCeilingV2.dimensions(800),"800 × 450")
        XCTAssertThrowsError(try NORenderCeilingV2.encode(width:801,baseline:baseline))
        let status=try NORenderCeilingV2.decode(Data([2,32,3,1,0,0,0,128,2,1]))
        XCTAssertEqual(status.actualWidth,640)
        XCTAssertTrue(status.applied)
        XCTAssertThrowsError(try NORenderCeilingV2.decode(Data([2,32,3,1,0,0,0,0,5,1])))
    }
}

extension NORenderCeilingV2Tests {
    func testAll26CustomCeilingsAndLegacyPreset() throws {
        let baseline=try NORenderCeilingV2.decode(Data([2,0,0,0,0,0,0,0,0,0]))
        let widths:[UInt16]=[0]+stride(from:480,through:1280,by:32).map(UInt16.init)
        XCTAssertEqual(widths.count,27)
        for width in widths {
            let data=try NORenderCeilingV2.encode(width:width,baseline:baseline)
            XCTAssertEqual(data.count,8)
            let raw=Array(data)
            XCTAssertEqual(NOTransactionV1.read16(raw,2),Int(width))
            let actual:UInt16=width==0 ? 640 : width
            let status=try NORenderCeilingV2.decode(Data([2,UInt8(truncatingIfNeeded:width),UInt8(width>>8),1,0,0,0,UInt8(truncatingIfNeeded:actual),UInt8(actual>>8),1]))
            XCTAssertEqual(status.width,width)
            XCTAssertEqual(status.actualWidth,actual)
            XCTAssertTrue(status.applied)
        }
        for width:UInt16 in [1,479,481,1279,1281,3840] {
            XCTAssertThrowsError(try NORenderCeilingV2.encode(width:width,baseline:baseline))
        }
        XCTAssertThrowsError(try NORenderCeilingV2.decode(Data([2,0,0,0,0,0,0,0,0,1])))
    }
}

extension NODisplayV2Tests {
    func testAllAspectAndOrientationFrames() throws {
        let baseline=try NODisplayV2.decode(Data([2,0,0,0,0,0,0,0,255,255]))
        for aspect:UInt8 in [0,1] {
            for orientation:UInt8 in [0,1,2] {
                let frame=try NODisplayV2.encode(aspect:aspect,orientation:orientation,baseline:baseline)
                let request=try NODisplayV2.request(frame)
                let applied=try NODisplayV2.decode(Data([2,aspect,orientation,2,1,0,0,0,aspect,orientation]))
                XCTAssertEqual(NODisplayV2.outcome(applied,request:request),.applied)
                XCTAssertEqual(request.orientation,orientation)
                XCTAssertEqual(request.aspect,aspect)
            }
        }
        XCTAssertThrowsError(try NODisplayV2.encode(aspect:2,orientation:0,baseline:baseline))
        XCTAssertThrowsError(try NODisplayV2.encode(aspect:0,orientation:3,baseline:baseline))
    }
}
