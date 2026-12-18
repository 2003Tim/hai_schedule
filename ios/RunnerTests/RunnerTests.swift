import XCTest

final class RunnerTests: XCTestCase {
  func testAppMetadata() throws {
    let info = try XCTUnwrap(Bundle.main.infoDictionary)
    XCTAssertEqual(info["CFBundleDisplayName"] as? String, "海大课表")
    let usage = try XCTUnwrap(info["NSPhotoLibraryUsageDescription"] as? String)
    XCTAssertFalse(usage.isEmpty)
  }
}
