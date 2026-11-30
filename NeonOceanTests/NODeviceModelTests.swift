import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NODeviceModelTests: XCTestCase {
    func testReadOnlyCommandBytes() throws {
        for command in [NODeviceCommand.info, .status, .diagnostics] {
            let object = try JSONDecoder().decode([String: String].self, from: command.encoded())
            XCTAssertEqual(object, ["op": command.rawValue])
        }
    }

    func testMissingSnapshotDoesNotBecomeZero() throws {
        let model = try NODeviceDecoder.decode(NODeviceStatus.self, from: Data(#"{"available":false}"#.utf8))
        try model.validate()
        XCTAssertNil(model.population)
        XCTAssertNil(model.oxygen)
        XCTAssertEqual(model.freshness(), .unavailable)
    }

    func testStatusFixtureAndFreshness() throws {
        let data = Data(#"{"available":true,"snapshotId":12,"savedAt":1000.25,"recovered":false,"population":9,"births":3,"deaths":1,"mutations":2,"mode":"view","timeScale":1.0,"scene":"mixed_ocean","oxygen":93.5,"quality":95.0,"nutrients":10.0,"broods":0,"territories":2,"relations":3}"#.utf8)
        let model = try NODeviceDecoder.decode(NODeviceStatus.self, from: data)
        try model.validate()
        XCTAssertEqual(model.population, 9)
        XCTAssertEqual(model.oxygen, 93.5)
        XCTAssertEqual(model.freshness(now: Date(timeIntervalSince1970: 1010)), .recent)
        XCTAssertEqual(model.freshness(now: Date(timeIntervalSince1970: 1031)), .stale)
        XCTAssertEqual(model.freshness(now: Date(timeIntervalSince1970: 990)), .clockMismatch)
    }

    func testRendererRecoveryAudit() throws {
        let valid = Data(#"{"available":true,"snapshotId":12,"savedAt":1000.25,"recovered":false,"population":9,"births":3,"deaths":1,"mutations":2,"mode":"view","timeScale":1.0,"scene":"mixed_ocean","oxygen":93.5,"quality":95.0,"nutrients":10.0,"broods":0,"territories":2,"relations":3,"rendererRecovery":{"from":9,"head":10,"promoted":11}}"#.utf8)
        let model=try NODeviceDecoder.decode(NODeviceStatus.self,from:valid)
        try model.validate()
        XCTAssertEqual(model.rendererRecovery?.source,9)
        XCTAssertEqual(model.rendererRecovery?.replaced,10)
        XCTAssertEqual(model.rendererRecovery?.promoted,11)
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:valid) as? [String:Any])
        object["rendererRecovery"]=["from":9,"head":10,"promoted":13]
        let invalid=try NODeviceDecoder.decode(NODeviceStatus.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertThrowsError(try invalid.validate())
    }

    func testInvalidAvailableSnapshotRejected() throws {
        let model = try NODeviceDecoder.decode(NODeviceStatus.self, from: Data(#"{"available":true,"population":5}"#.utf8))
        XCTAssertThrowsError(try model.validate())
    }

    func testDiagnosticsNullAndHeartbeat() throws {
        let data = Data(#"{"architecture":"aarch64","cpuTemperatureC":null,"memoryKiB":{"MemTotal":1024,"MemAvailable":512},"engine":{"fps":30.5,"quality":"medium","memoryBytes":1000,"timestamp":1000.0}}"#.utf8)
        let value = try NODeviceDecoder.decode(NODeviceDiagnostics.self, from: data)
        XCTAssertNil(value.cpuTemperatureC)
        XCTAssertEqual(value.memoryKiB?.available, 512)
        XCTAssertEqual(value.engine?.fps, 30.5)
        XCTAssertNil(value.diskFreeBytes)
    }

    func testDiagnosticReportAllowlistAndStaleFence() throws {
        let bytes = Data(#"{"architecture":"private-device","world":{"snapshotId":45},"engine":{"scene":"private-scene"},"performance":{"stale":false,"fps":27,"droppedSimSeconds":0.5,"completedSimSteps":180,"token":"secret","worldId":"private-world"}}"#.utf8)
        let value = try NODeviceDecoder.decode(NODeviceDiagnostics.self, from: bytes)
        let report = try value.redactedReport()
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String:Any])
        XCTAssertEqual(result["fps"] as? Double, 27)
        XCTAssertEqual(result["droppedSimSeconds"] as? Double, 0.5)
        XCTAssertEqual(result["completedSimSteps"] as? Double, 180)
        XCTAssertFalse(report.contains("private"))
        XCTAssertFalse(report.contains("secret"))
        XCTAssertNil(result["snapshotId"])
        let stale = try NODeviceDecoder.decode(NODeviceDiagnostics.self, from: Data(#"{"performance":{"stale":true,"fps":100}}"#.utf8))
        let staleReport = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try stale.redactedReport().utf8)) as? [String:Any])
        XCTAssertEqual(staleReport["sampleStale"] as? Bool, true)
        XCTAssertNil(staleReport["fps"])
    }

    func testInfoAndDuplicateKeys() throws {
        let data = Data(#"{"device":"NeonOcean","protocol":1,"architecture":"aarch64","resourceEngine":"1.2.0","databaseSchema":2,"capabilities":["status","diagnostics"]}"#.utf8)
        let value = try NODeviceDecoder.decode(NODeviceInfo.self, from: data)
        XCTAssertEqual(value.protocolVersion, 1)
        XCTAssertTrue(value.capabilities.contains("diagnostics"))
        XCTAssertThrowsError(try NODeviceDecoder.decode(NODeviceStatus.self, from: Data(#"{"available":false,"available":true}"#.utf8)))
    }
}
