import Foundation
import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOTransactionV1Tests: XCTestCase {
    private let rid: UInt32 = 0x12345678

    func testGoldenRequestFrames() throws {
        XCTAssertEqual(try NOTransactionV1.begin(id: rid, length: 15), Data([1,32,0x78,0x56,0x34,0x12,15,0]))
        XCTAssertEqual(try NOTransactionV1.fragment(id: rid, offset: 12, bytes: Data([0x61,0x62,0x63]), writeLength: 20),
                       Data([1,33,0x78,0x56,0x34,0x12,12,0,0x61,0x62,0x63]))
        XCTAssertEqual(try NOTransactionV1.execute(id: rid), Data([1,34,0x78,0x56,0x34,0x12]))
        XCTAssertEqual(try NOTransactionV1.cancel(id: rid), Data([1,35,0x78,0x56,0x34,0x12]))
        XCTAssertEqual(try NOTransactionV1.readReply(id: rid, offset: 300), Data([1,36,0x78,0x56,0x34,0x12,44,1]))
    }

    func testFragmentBoundsAndZeroID() throws {
        XCTAssertEqual(try NOTransactionV1.fragmentLimit(writeLength: 20), 12)
        XCTAssertEqual(try NOTransactionV1.fragmentLimit(writeLength: 512), 172)
        XCTAssertThrowsError(try NOTransactionV1.fragmentLimit(writeLength: 8))
        XCTAssertThrowsError(try NOTransactionV1.begin(id: 0, length: 1))
        XCTAssertThrowsError(try NOTransactionV1.begin(id: rid, length: 16385))
        XCTAssertThrowsError(try NOTransactionV1.fragment(id: rid, offset: 0, bytes: Data(repeating: 0, count: 13), writeLength: 20))
    }

    func testAckGoldenAndValidation() throws {
        let raw = Data([1,160,0x78,0x56,0x34,0x12,0,0x2c,1,0,0,0,0])
        let result = try NOTransactionV1.decode(raw)
        XCTAssertEqual(try NOTransactionV1.checkedAck(result, id: rid, offset: 300).offset, 300)
        XCTAssertThrowsError(try NOTransactionV1.checkedAck(result, id: 9))
        XCTAssertThrowsError(try NOTransactionV1.checkedAck(result, id: rid, offset: 301))
        var revision = raw; revision[9] = 1
        XCTAssertThrowsError(try NOTransactionV1.checkedAck(NOTransactionV1.decode(revision), id: rid))
        var busy = raw; busy[6] = 3
        XCTAssertThrowsError(try NOTransactionV1.checkedAck(NOTransactionV1.decode(busy), id: rid)) {
            XCTAssertEqual($0 as? NOTransactionV1.Failure, .rejected(.busy))
        }
    }

    func testMalformedFrameRejected() {
        for raw in [[UInt8](), [2,160,1,0,0,0,0,0,0,0,0,0,0], [1,160,0,0,0,0,0,0,0,0,0,0,0], [1,160,1,0,0,0,99,0,0,0,0,0,0], [1,161,1,0,0,0,12,0,0,0,1]] {
            XCTAssertThrowsError(try NOTransactionV1.decode(Data(raw)))
        }
    }

    func testPageAssemblyExactAndOrder() throws {
        let first = Data([1,161,0x78,0x56,0x34,0x12,12,0,0,0] + Array("0123456789".utf8))
        let last = Data([1,161,0x78,0x56,0x34,0x12,12,0,10,0] + Array("ab".utf8))
        var result = try NOTransactionV1.Assembly(requestID: rid, total: 12)
        XCTAssertThrowsError(try result.append(NOTransactionV1.decode(last)))
        try result.append(NOTransactionV1.decode(first))
        XCTAssertFalse(result.complete)
        XCTAssertThrowsError(try result.append(NOTransactionV1.decode(first)))
        try result.append(NOTransactionV1.decode(last))
        XCTAssertTrue(result.complete)
        XCTAssertEqual(result.bytes, Data("0123456789ab".utf8))
        XCTAssertThrowsError(try result.append(NOTransactionV1.decode(last)))
    }

    func testPageRejectsDifferentTotalAndRequestID() throws {
        var assembly = try NOTransactionV1.Assembly(requestID: rid, total: 2)
        XCTAssertThrowsError(try assembly.append(.page(.init(requestID: 1, total: 2, offset: 0, bytes: Data([1,2])))))
        XCTAssertThrowsError(try assembly.append(.page(.init(requestID: rid, total: 3, offset: 0, bytes: Data([1,2,3])))))
        XCTAssertThrowsError(try NOTransactionV1.Assembly(requestID: rid, total: 0))
    }
}
