import XCTest
@testable import BoardCore

final class CloudWorkspaceSyncTests: XCTestCase {
    func testSyncUsesNativeDefaultsForIncompatibleCanvasFormattingAndPreservesWebValues() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try BoardStore(directory: directory)
        let server = try XCTUnwrap(URL(string: "http://127.0.0.1:8080"))
        let response = Data("""
            {"revision":7,"state":{"boards":[{
                "id":"web-board","title":"From web",
                "notes":[
                    {"id":"a","text":"Remote note","x":0,"y":0,"width":200,"height":100,"color":"#F1F2F3","fontSize":"15","strokeStyle":"hairline"},
                    {"id":"b","text":"Styled note","x":250,"y":0,"width":200,"height":100,"color":"#F1F2F3","fontSize":22,"strokeStyle":"dashed"}
                ],
                "groups":[{"id":"g","title":"Group","x":0,"y":0,"width":200,"height":150,"color":false}],
                "connections":[{"id":"edge","from":"a","to":"b","arrow":false,"direction":"forward","route":"elbow"}]
            }],"lists":[]}}
            """.utf8)

        let sync = CloudWorkspaceSync(store: store, server: server, userID: "test-user") { request in
            let reply = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200,
                                                     httpVersion: nil, headerFields: nil))
            XCTAssertEqual(request.httpMethod, "GET")
            return (response, reply)
        }
        try await sync.synchronize()
        let board = try XCTUnwrap(store.list().first)
        XCTAssertEqual(board.notes.first?.text, "Remote note")
        XCTAssertNil(board.notes.first?.fontSize)
        XCTAssertNil(board.notes.first?.strokeStyle)
        XCTAssertEqual(board.notes.last?.fontSize, 22)
        XCTAssertEqual(board.notes.last?.strokeStyle, .dashed)
        XCTAssertEqual(board.groups.first?.color, "#E6E9F5")
        XCTAssertEqual(board.connections.first?.effectiveDirection, ConnectionDirection.none)
        XCTAssertEqual(board.connections.first?.effectiveRoute, .straight)

        var edited = board
        edited.notes[0].text = "Edited on Mac"
        _ = try store.replace(edited, expectedRevision: board.revision, actor: "Mac")
        let uploaded = expectation(description: "Uploaded the Mac note edit")
        let upload = CloudWorkspaceSync(store: store, server: server, userID: "test-user") { request in
            let reply = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200,
                                                     httpVersion: nil, headerFields: nil))
            guard request.httpMethod == "PUT" else { return (response, reply) }
            let write = try JSONDecoder().decode(CloudJSON.self, from: try XCTUnwrap(request.httpBody))
            let sent = try XCTUnwrap(write["state"])
            let sentBoard = try XCTUnwrap(try sent["boards"]?.items.first)
            let sentNote = try XCTUnwrap(try sentBoard["notes"]?.items.first)
            let sentGroup = try XCTUnwrap(try sentBoard["groups"]?.items.first)
            let sentConnection = try XCTUnwrap(try sentBoard["connections"]?.items.first)
            XCTAssertEqual(sentNote["text"], .string("Edited on Mac"))
            XCTAssertEqual(sentNote["fontSize"], .string("15"))
            XCTAssertEqual(sentNote["strokeStyle"], .string("hairline"))
            XCTAssertEqual(sentGroup["color"], .bool(false))
            XCTAssertEqual(sentConnection["direction"], .string("forward"))
            XCTAssertEqual(sentConnection["route"], .string("elbow"))
            uploaded.fulfill()
            return (try JSONEncoder().encode(CloudJSON.object(["revision": .number(8), "state": sent])), reply)
        }
        try await upload.synchronize()
        await fulfillment(of: [uploaded], timeout: 1)
        XCTAssertEqual(try store.list().first?.notes.first?.text, "Edited on Mac")
    }
}
