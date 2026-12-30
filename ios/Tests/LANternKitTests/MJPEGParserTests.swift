import XCTest
@testable import LANternKit

final class MJPEGParserTests: XCTestCase {
    func testExtractsFramesAcrossChunksAndSkipsHeaders() {
        var parser = MJPEGParser()
        let header = Data("--frame\r\nContent-type: image/jpeg\r\n\r\n".utf8)
        let a = Data([0xFF, 0xD8, 1, 2, 0xFF, 0xD9])
        let b = Data([0xFF, 0xD8, 3, 0xFF, 0x00, 0xFF, 0xD9])
        XCTAssertEqual(parser.append(header + a.prefix(3)), [])
        XCTAssertEqual(parser.append(a.dropFirst(3) + header + b.dropLast()), [a])
        XCTAssertEqual(parser.append(b.suffix(1)), [b])
    }

    func testDropsOversizedGarbage() {
        var parser = MJPEGParser(limit: 4)
        XCTAssertEqual(parser.append(Data([0xFF, 0xD8, 1, 2, 3, 4])), [])
        XCTAssertEqual(parser.append(Data([0xFF, 0xD9])), [])
    }
}
