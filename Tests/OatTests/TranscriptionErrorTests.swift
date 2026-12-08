import XCTest
@testable import Oat

final class TranscriptionErrorTests: XCTestCase {
    func testErrorDescriptions() {
        XCTAssertTrue(TranscriptionError.modelNotLoaded.errorDescription!.contains("model"))
        XCTAssertTrue(TranscriptionError.noResults.errorDescription!.contains("No transcription"))
    }
}
