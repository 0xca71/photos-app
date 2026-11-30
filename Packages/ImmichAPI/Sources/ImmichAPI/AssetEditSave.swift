import CloudCore
import Foundation
import OpenAPIRuntime

public struct AssetEditSaveResult: Sendable, Equatable {
    public let operationID: String
    public let assetID: String
    public let resultAssetID: String?
    public let mode: CloudEditSaveMode
    public let status: CloudEditSaveStatus
    public let error: String?
}

extension Client {
    public func saveRenderedEdit(
        at fileURL: URL,
        fileName: String,
        assetID: String,
        mode: CloudEditSaveMode,
        expectedVersion: Date,
        idempotencyKey: String
    ) async throws -> AssetEditSaveResult {
        let data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        let dates = ImmichDateTranscoder()
        let parts: [Components.Schemas.AssetEditSaveFileCreateDto] = [
            .file(.init(payload: .init(body: HTTPBody(data)), filename: fileName)),
            .mode(.init(payload: .init(body: HTTPBody(mode.rawValue)))),
            .expectedVersion(.init(payload: .init(body: HTTPBody(try dates.encode(expectedVersion))))),
            .idempotencyKey(.init(payload: .init(body: HTTPBody(idempotencyKey)))),
        ]

        do {
            switch try await saveAssetEditFile(
                path: .init(id: assetID),
                body: .multipartForm(MultipartBody(parts))
            ) {
            case .created(let response):
                return try AssetEditSaveResult(response.body.json)
            case .undocumented(let status, let payload):
                throw await APIError.from(statusCode: status, payload: payload, operation: "save the edited image")
            }
        } catch {
            throw APIError.wrap(error, operation: "Save edited image")
        }
    }

    public func renderedEditOperation(assetID: String, operationID: String) async throws -> AssetEditSaveResult {
        do {
            switch try await getAssetEditSave(path: .init(id: assetID, operationId: operationID)) {
            case .ok(let response):
                return try AssetEditSaveResult(response.body.json)
            case .undocumented(let status, let payload):
                throw await APIError.from(statusCode: status, payload: payload, operation: "check edited image")
            }
        } catch {
            throw APIError.wrap(error, operation: "Check edited image")
        }
    }
}

private extension AssetEditSaveResult {
    init(_ dto: Components.Schemas.AssetEditSaveResponseDto) throws {
        guard let mode = CloudEditSaveMode(rawValue: dto.mode.rawValue),
              let status = CloudEditSaveStatus(rawValue: dto.status.rawValue) else {
            throw APIError(kind: .decoding, message: String(localized: "The server returned an unknown edit status."))
        }
        self.init(
            operationID: dto.id,
            assetID: dto.assetId,
            resultAssetID: dto.resultAssetId,
            mode: mode,
            status: status,
            error: dto.error
        )
    }
}
