import Foundation

func testFavoriteData() throws {
    // Decode the previous keychain schema without ever opening a real keychain.
    let old = Data(#"{"application":77,"userId":33,"name":"demo","session":"fixture","hook":"fixture","consent":true}"#.utf8)
    var p = try JSONDecoder().decode(Profile.self, from:old)
    precondition(p.consent && p.selectedIDs.isEmpty && p.session == "fixture")
    p.favoriteIDs = [2, 44, 44, 5_873_222_333]
    let encoded = try JSONEncoder().encode(p)
    let copy = try JSONDecoder().decode(Profile.self, from:encoded)
    precondition(copy.selectedIDs == [2, 44, 5_873_222_333])
    precondition(copy.userId == 33 && copy.consent && copy.hook == "fixture")
    let other = Profile(application:77, userId:88, name:"another", session:"fixture")
    precondition(other.selectedIDs.isEmpty)
    for ids: [Int64] in [[0], [-1], [33], Array(repeating:1,count:Profile.favoriteLimit+1)] {
        p.favoriteIDs = ids
        precondition(p.selectedIDs.isEmpty)
    }

    func page(_ ids: [Int64], token: Int = 5, owner: Int64 = 33, done: Bool = true) -> Packet {
        ["event":"contacts", "request_id":token, "user_id":owner, "done":done,
         "items":ids.map { ["id":$0, "name":"同名联系人"] as Packet }]
    }
    var lookup = ContactRequest(token:5,account:33)
    guard case .waiting = lookup.receive(page([71],token:4)) else { fatalError("Stale response") }
    guard case .waiting = lookup.receive(page([33, 7, 42, 0],done:false)) else { fatalError("Partial contact list") }
    guard case .ready(let rows) = lookup.receive(page([42, 2, 5_873_222_333])) else { fatalError("Missing final page") }
    precondition(rows.map(\.id) == [2,7,42,5_873_222_333])
    for packet in [page([7],owner:88), page(Array(repeating:7,count:49)),
                   ["event":"contacts_error", "request_id":5]] {
        var newLookup = ContactRequest(token:5,account:33)
        guard case .failed = newLookup.receive(packet) else { fatalError("Unexpected contacts accepted") }
    }
    print("Legacy profile migration, account isolation and paged contact selection OK")
}
