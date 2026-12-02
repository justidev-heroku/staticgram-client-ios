import XCTest
import TelegramApi

final class StaticGramMoneyPrivacyTests: XCTestCase {
    func testSetRequestCarriesUserAndGroupExceptions() throws {
        let rules: [Api.InputPrivacyRule] = [
            .inputPrivacyValueAllowUsers(.init(users: [.inputUser(.init(userId: 123, accessHash: 456))])),
            .inputPrivacyValueDisallowChatParticipants(.init(chats: [987])),
            .inputPrivacyValueAllowContacts
        ]
        let (_, body, _) = sgApiSetMoneyPrivacy(rules: rules)
        let reader = BufferReader(body)
        XCTAssertEqual(reader.readInt32(), Int32(bitPattern: 0xf59b65ff))
        XCTAssertEqual(reader.readInt32(), 0x1cb5c415)
        XCTAssertEqual(reader.readInt32(), 3)
        let allowSignature = try XCTUnwrap(reader.readInt32())
        guard case let .inputPrivacyValueAllowUsers(data)? = Api.parse(reader, signature: allowSignature) as? Api.InputPrivacyRule,
              case let .inputUser(user)? = data.users.first else {
            return XCTFail("Missing allow-user exception")
        }
        XCTAssertEqual(user.userId, 123)
        XCTAssertEqual(user.accessHash, 456)
        let denySignature = try XCTUnwrap(reader.readInt32())
        guard case let .inputPrivacyValueDisallowChatParticipants(data)? = Api.parse(reader, signature: denySignature) as? Api.InputPrivacyRule else {
            return XCTFail("Missing deny-group exception")
        }
        XCTAssertEqual(data.chats, [987])
        let baseSignature = try XCTUnwrap(reader.readInt32())
        guard case .inputPrivacyValueAllowContacts? = Api.parse(reader, signature: baseSignature) as? Api.InputPrivacyRule else {
            return XCTFail("Missing contacts rule")
        }
    }

    func testGetResponsePreservesExceptionsAndRejectsTruncation() {
        let response = Api.account.PrivacyRules.privacyRules(.init(rules: [
            .privacyValueDisallowUsers(.init(users: [123])),
            .privacyValueAllowAll
        ], chats: [], users: []))
        let data = Buffer()
        response.serialize(data, true)
        let (_, _, parser) = sgApiGetMoneyPrivacy()
        guard case let .privacyRules(parsed)? = parser.parse(data),
              case let .privacyValueDisallowUsers(users)? = parsed.rules.first else {
            return XCTFail("Missing saved exception")
        }
        XCTAssertEqual(users.users, [123])
        let truncated = Buffer()
        truncated.appendInt32(0x50a04e45)
        XCTAssertNil(parser.parse(truncated))
    }
}
