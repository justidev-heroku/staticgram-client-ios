import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

final class StaticGramStarsReceiptTests: XCTestCase {
    private func roundTrip(_ action: TelegramMediaActionType) -> TelegramMediaActionType {
        let encoder = PostboxEncoder()
        action.encode(encoder)
        return TelegramMediaActionType(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    private func decode(_ action: Api.MessageAction) -> TelegramMediaActionType? {
        let buffer = Buffer()
        action.serialize(buffer, true)
        guard let decoded = Api.parse(buffer) as? Api.MessageAction else { return nil }
        return telegramMediaActionFromApiAction(decoded)?.action
    }

    func testOutgoingReceiptRoundTripsWithUnicodeComment() {
        let comment = "Подарок 🌟 <b>текст</b>"
        guard let action = self.decode(.messageActionSgStarsTransfer(.init(flags: 3, stars: 42, transactionId: "tx-42", comment: comment))),
              case let .customText(_, _, attributes) = self.roundTrip(action),
              let receipt = attributes?.sgStarsReceipt else {
            return XCTFail("Missing receipt")
        }
        XCTAssertEqual(receipt.amount, 42)
        XCTAssertTrue(receipt.outgoing)
        XCTAssertEqual(receipt.transactionId, "tx-42")
        XCTAssertEqual(receipt.comment, comment)
    }

    func testIncomingReceiptAcceptsAbsentCommentAndLargeAmount() {
        guard let action = self.decode(.messageActionSgStarsTransfer(.init(flags: 0, stars: Int64.max, transactionId: "tx-in", comment: nil))),
              case let .customText(_, _, attributes) = self.roundTrip(action),
              let receipt = attributes?.sgStarsReceipt else {
            return XCTFail("Missing receipt")
        }
        XCTAssertEqual(receipt.amount, Int64.max)
        XCTAssertFalse(receipt.outgoing)
        XCTAssertNil(receipt.comment)
    }

    func testOrdinaryServiceTextDoesNotBecomeAReceipt() {
        guard let action = self.decode(.messageActionCustomAction(.init(message: "+42 ★\n#tx-42"))),
              case let .customText(_, _, attributes) = self.roundTrip(action) else {
            return XCTFail("Missing service text")
        }
        XCTAssertNil(attributes?.sgStarsReceipt)
    }
}
