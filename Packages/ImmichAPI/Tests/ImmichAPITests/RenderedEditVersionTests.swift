import CloudCore
import Foundation
import HTTPTypes
import ImmichAPI
import OpenAPIRuntime
import Testing

@Suite struct RenderedEditVersionTests {
    @Test(arguments: [CloudEditSaveMode.copy, .overwrite])
    func consecutiveCropsPreserveEachServerVersion(mode: CloudEditSaveMode) async throws {
        let transport = EditTransport(mode: mode)
        let client = Client(serverURL: URL(string: "https://gallery.test")!, configuration: .init(dateTranscoder: ImmichDateTranscoder()), transport: transport)
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([1]).write(to: file)

        for _ in 0..<2 {
            let response = try await client.getAssetInfo(path: .init(id: "crop"))
            let asset = try response.ok.body.json
            let result = try await client.saveRenderedEdit(
                at: file,
                fileName: "crop.heic",
                assetID: asset.id,
                mode: mode,
                expectedVersion: asset.updatedAt,
                idempotencyKey: UUID().uuidString
            )
            #expect(result.status == .completed)
        }
        #expect(await transport.saveCount == 2)
    }
}

private actor EditTransport: ClientTransport {
    let mode: CloudEditSaveMode
    // The previous Date round trip sent .001Z for this timestamp.
    private var version = "2026-11-30T12:00:00.002Z"
    private(set) var saveCount = 0

    func send(_ request: HTTPRequest, body: HTTPBody?, baseURL: URL, operationID: String) async throws -> (HTTPResponse, HTTPBody?) {
        let json: HTTPFields = [.contentType: "application/json"]
        switch (request.method, request.path) {
        case (.get, "/assets/crop"):
            return (.init(status: .ok, headerFields: json), HTTPBody("""
                {"id":"crop","updatedAt":"\(version)","createdAt":"2026-01-01T00:00:00Z",
                 "fileCreatedAt":"2026-01-01T00:00:00Z","fileModifiedAt":"2026-01-01T00:00:00Z",
                 "localDateTime":"2026-01-01T00:00:00Z","type":"IMAGE","visibility":"timeline",
                 "originalFileName":"crop.heic","originalPath":"/crop.heic","ownerId":"owner","checksum":"AQ==",
                 "hasMetadata":true,"isArchived":false,"isEdited":false,"isFavorite":false,"isOffline":false,"isTrashed":false}
                """))
        case (.post, "/assets/crop/edit-save/file"):
            let body = try #require(body)
            let parts = try await String(collecting: body, upTo: 8192).components(separatedBy: "\r\n--")
            let versionPart = parts.first { $0.contains(#"name="expectedVersion""#) }
            guard versionPart?.hasSuffix("\r\n\r\n\(version)") == true else { return (.init(status: .conflict), nil) }
            saveCount += 1
            version = "2026-11-30T12:00:00.00\(saveCount + 2)Z"
            return (.init(status: .created, headerFields: json), HTTPBody("""
                {"id":"operation","assetId":"crop","mode":"\(mode.rawValue)","status":"completed"}
                """))
        default:
            throw URLError(.unsupportedURL)
        }
    }
}
