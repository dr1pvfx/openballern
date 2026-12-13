import Foundation
import XCTest
@testable import OpenZwift

final class ClubsTests: XCTestCase {
    private let key = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

    func testInviteLinkIsScopedToSignedInServer() throws {
        let server = try XCTUnwrap(OnlineServer("https://ballern.example"))
        let link = try ClubInviteLink.url(server: server, token: key)
        XCTAssertEqual(link.absoluteString, "https://ballern.example/club-invite#\(key)")
        XCTAssertEqual(try ClubInviteLink.token(from: " \(link.absoluteString)\n", server: server), key)
        XCTAssertEqual(try ClubInviteLink.token(from: "https://BALLERN.example:443/club-invite#\(key)", server: server), key)
        for link in [
            "https://other.example/club-invite#\(key)",
            "https://ballern.example:444/club-invite#\(key)",
            "https://ballern.example@other.example/club-invite#\(key)",
            "https://rider@ballern.example/club-invite#\(key)",
            "https://ballern.example/club-invite?token=\(key)",
            "https://ballern.example/club-invite?other=1#\(key)",
            "https://ballern.example/club-invite#\(key.dropLast())B"
        ] {
            XCTAssertThrowsError(try ClubInviteLink.token(from: link, server: server), link)
        }
    }

    func testEmailDraftEncodesRecipientSubjectAndLink() throws {
        let server = try XCTUnwrap(OnlineServer("https://ballern.example"))
        let invite = try ClubInviteLink.url(server: server, token: key)
        let draft = try ClubEmailDraft("rider+clubs@example.org")
        let mail = try draft.url(club: "Sprints & Hills?", invite: invite)
        let parts = try XCTUnwrap(URLComponents(url: mail, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "mailto")
        XCTAssertEqual(parts.path, "rider+clubs@example.org")
        XCTAssertEqual(parts.queryItems?.map(\.name), ["subject", "body"])
        XCTAssertEqual(parts.queryItems?.first?.value, "Join Sprints & Hills? on openballern")
        XCTAssertTrue(parts.queryItems?.last?.value?.contains(invite.absoluteString) == true)
        XCTAssertThrowsError(try ClubEmailDraft("rider@example.org,other@example.org"))
        XCTAssertThrowsError(try ClubEmailDraft("rider@example.org\nBcc: other@example.org"))
    }
}
