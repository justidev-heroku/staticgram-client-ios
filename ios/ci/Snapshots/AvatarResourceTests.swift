import ComponentsKit
import UIKit
import XCTest

// These checks must run even before any transfer-panel snapshots have been recorded.
final class AvatarResourceTests: XCTestCase {
    @MainActor
    func testSingleAvatarImage() throws {
        try checkImage(AvatarVM().placeholder)
    }

    @MainActor
    func testGroupAvatarImage() throws {
        try checkImage(AvatarItemVM().placeholder)
    }

    @MainActor
    private func checkImage(_ placeholder: AvatarVM.Placeholder) throws {
        guard case let .image(source) = placeholder else {
            return XCTFail("Expected the default avatar image")
        }
        let image = try XCTUnwrap(source.uiImage, "Could not load avatar_placeholder")
        XCTAssertGreaterThan(image.size.width, 0)
        XCTAssertGreaterThan(image.size.height, 0)
    }
}
