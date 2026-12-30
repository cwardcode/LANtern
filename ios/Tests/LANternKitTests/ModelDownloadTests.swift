import XCTest
@testable import LANternKit

final class ModelDownloadTests: XCTestCase {
    func testSavesModelsAndAttachmentsButShowsPages() {
        XCTAssertTrue(ModelDownload.shouldSave(filename: "a.STL", mimeType: "text/plain", disposition: nil, canShow: true))
        XCTAssertTrue(ModelDownload.shouldSave(filename: "a", mimeType: "x", disposition: "Attachment; filename=a", canShow: true))
        XCTAssertFalse(ModelDownload.shouldSave(filename: "part.stl", mimeType: "text/html", disposition: nil, canShow: true))
        XCTAssertFalse(ModelDownload.shouldSave(filename: "photo.jpg", mimeType: "image/jpeg", disposition: nil, canShow: true))
    }

    func testZipChoicesAreParsed() {
        XCTAssertEqual(ProxyClient.zipChoices(#"{"detail":{"choose":["a.stl","b.3mf"]}}"#), ["a.stl", "b.3mf"])
        XCTAssertNil(ProxyClient.zipChoices(#"{"detail":"Unknown job"}"#))
    }
}
