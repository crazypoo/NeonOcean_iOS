import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NODeviceModelTests: XCTestCase {
    func testScaleRosterRoundTripAndPinnedPages() throws {
        for n in [200,500,1000] {
            var cache=NOScaleRosterPage.Accumulator()
            for offset in stride(from:0,to:n,by:20) {
                let ids=(offset..<min(n,offset+20)).map { i in
                    ["uuid":String(format:"00000000-0000-4000-8000-%012d",i),
                     "species":i%2==0 ? "neon_fish":"krill","kind":i%2==0 ? "individual":"proxy"]
                }
                var json:[String:Any]=["available":true,"version":1,"snapshotId":Int64(4294967796),
                    "worldId":"legacy","worldEpoch":7,"total":n,"individualCount":n/2,"proxyCount":n/2,
                    "offset":offset,"items":ids]
                if offset+ids.count<n { json["nextOffset"]=offset+ids.count }
                let request=try NODeviceCommand.scaleRoster(offset:offset,limit:20,stamp:cache.stamp).encoded()
                XCTAssertEqual((try JSONSerialization.jsonObject(with:request) as? [String:Any])?["offset"] as? Int,offset)
                let data=try JSONSerialization.data(withJSONObject:json)
                XCTAssertLessThan(data.count,16384)
                let page=try NODeviceDecoder.decode(NOScaleRosterPage.self,from:data)
                try cache.append(page,limit:20)
            }
            XCTAssertEqual(cache.complete?.count,n)
            XCTAssertEqual(cache.stamp?.snapshotId,4294967796)
        }
        XCTAssertThrowsError(try NODeviceCommand.scaleRoster(offset:500,limit:20,stamp:nil).encoded())
        let bad = Data(#"{"available":false,"version":1,"error":"snapshot_changed"}"#.utf8)
        let stale=try JSONDecoder().decode(NOScaleRosterPage.self,from:bad)
        XCTAssertThrowsError(try stale.validate(offset:20,limit:20,expected:.init(snapshotId:1,worldId:nil,worldEpoch:nil)))
    }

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


extension NODeviceModelTests {
    func testWorldDeltaCursorAndBaseline() throws {
        let cursor=NOWorldDelta.Cursor(session:"12:34",vector:["1","2","3"])
        let request=try NODeviceCommand.worldDelta(cursor).encoded()
        let object=try XCTUnwrap(JSONSerialization.jsonObject(with:request) as? [String:Any])
        XCTAssertEqual(object["op"] as? String,"world_delta")
        XCTAssertEqual(NODeviceCommand.worldDelta(cursor).capability,"world_delta_v1")
        XCTAssertThrowsError(try NODeviceCommand.worldDelta(.init(session:"invalid",vector:["1"])).encoded())
        let id="11111111-1111-4111-8111-111111111111"
        let data=Data("""
        {"available":true,"version":1,"cursor":{"session":"12:34","vector":["1","2","3"]},"fields":[1,1,1,1,1,1],"environment":[90,95,24,35,0.7,0.8],"nutrients":12,"stocks":{"phyto":650,"zoo":360,"krill":300,"seaweed":400,"forage":250,"benthos":220},"vitals":{"reset":true,"ids":["\(id)"],"removed":[],"masks":[16383],"width":8,"rows":[1,2,3,4,100,90,0,82]},"ages":{"reset":true,"ready":true,"ids":["\(id)"],"masks":[15],"width":4,"rows":[1,2,3,4]}}
        """.utf8)
        let value=try JSONDecoder().decode(NOWorldDelta.self,from:data)
        var cache=NOWorldDelta.Cache()
        try cache.apply(value,expectedWorld:nil)
        XCTAssertEqual(cache.cursor,cursor)
        XCTAssertEqual(cache.residents[id]?.count,8)
        XCTAssertEqual(cache.ages[id]?.count,4)
        let stale=try JSONDecoder().decode(NOWorldDelta.self,from:Data(String(decoding:data,as:UTF8.self).replacingOccurrences(of:"[\"1\",\"2\",\"3\"]",with:"[\"0\",\"1\",\"2\"]").utf8))
        XCTAssertThrowsError(try cache.apply(stale,expectedWorld:nil))
        XCTAssertEqual(cache.cursor,cursor)
    }
}
