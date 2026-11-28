import XCTest
@testable import NeonOcean_iOS

nonisolated final class NOFoundationTests: XCTestCase {
    func testTabIdentityAndOrder() {
        XCTAssertEqual(NOTab.allCases.map(\.rawValue), ["dashboard", "life", "scenes", "settings"])
        XCTAssertEqual(Set(NOTab.allCases.map(\.rawValue)).count, 4)
        XCTAssertEqual(Set(NOTab.allCases.map(\.titleKey)).count, 4)
    }

    func testConfigurationBaseline() {
        XCTAssertEqual(NOAppConfig.minimumOS, "17.0")
        XCTAssertEqual(NOAppConfig.ptoolsRevision.count, 40)
        XCTAssertEqual(NOAppConfig.raspberryRevision.count, 40)
        XCTAssertGreaterThan(NOAppConfig.contentMaxWidth, 320)
    }

    func testTabLocalizationKeysResolve() {
        for tab in NOTab.allCases {
            XCTAssertNotEqual(NOL10n.text(tab.titleKey), tab.titleKey)
        }
    }
}
