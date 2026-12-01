import Foundation

/// Closed read-only command set. No arbitrary JSON or mutation API.
nonisolated enum NODeviceCommand: Sendable {
    case info, status, diagnostics
    case worldDelta(NOWorldDelta.Cursor?)
    case bootstrapStatus, oceanCatalog, oceanBiomes(String), worldList
    case foodWeb(biome: String, offset: Int, limit: Int)
    case foodWebExtended(biome: String, offset: Int, limit: Int)
    case foodWebCurrent(offset:Int,limit:Int,stamp:NOCurrentFoodWebPage.Stamp?,includeInteractions:Bool=false)
    case creatures(offset: Int, limit: Int)
    case companions(offset:Int,limit:Int)
    case events(offset: Int, limit: Int)
    case territories(offset: Int, limit: Int)
    case relations(offset: Int, limit: Int)
    case individual(uuid: String)
    case lineage(uuid: String)
    var rawValue: String {
        switch self {
        case .foodWeb: "food_web"
        case .foodWebExtended: "food_web_extended"
        case .foodWebCurrent: "food_web_current"
        case .worldList: "world_list"
        case .bootstrapStatus: "bootstrap_status"
        case .oceanCatalog: "ocean_catalog"
        case .oceanBiomes: "ocean_biomes"
        case .worldDelta: "world_delta"
        case .info: "info"
        case .status: "status"
        case .diagnostics: "diagnostics"
        case .creatures: "creatures"
        case .companions: "companions"
        case .events: "events"
        case .territories: "territories"
        case .relations: "relations"
        case .individual: "individual"
        case .lineage: "lineage"
        }
    }
    var capability: String { rawValue == "world_delta" ? "world_delta_v1" : rawValue }
    func encoded() throws -> Data {
        struct Request: Encodable {
            let op: String
            var offset: Int? = nil
            var limit: Int? = nil
            var uuid: String? = nil
            var oceanId: String? = nil
            var biomeId: String? = nil
            var snapshotId:Int64? = nil
            var worldId:String? = nil
            var worldEpoch:Int? = nil
            var includeInteractions:Bool? = nil
            var cursor:NOWorldDelta.Cursor? = nil
        }
        var request = Request(op: rawValue)
        switch self {
        case .creatures(let offset, let limit),.companions(let offset,let limit), .events(let offset, let limit),
             .territories(let offset, let limit), .relations(let offset, let limit):
            let maximum: Int
            switch self {
            case .creatures,.companions: maximum = 100
            case .events: maximum = 512
            case .territories: maximum = 64
            case .relations: maximum = 768
            default: throw NOLifeFailure.invalid
            }
            guard (0...maximum).contains(offset), (1...20).contains(limit) else { throw NOLifeFailure.invalid }
            request.offset = offset; request.limit = limit
        case .foodWeb(let biome, let offset, let limit), .foodWebExtended(let biome, let offset, let limit):
            guard NOFoodWebPage.biomes.contains(biome), (0...10000).contains(offset), (1...20).contains(limit) else { throw NOLifeFailure.invalid }
            request.biomeId = biome; request.offset = offset; request.limit = limit
        case .foodWebCurrent(let offset,let limit,let stamp,let includeInteractions):
            guard (0...10000).contains(offset),(1...20).contains(limit),stamp.map({$0.valid}) ?? (offset==0) else { throw NOLifeFailure.invalid }
            request.offset=offset;request.limit=limit
            request.snapshotId=stamp?.snapshotId;request.worldId=stamp?.worldId;request.worldEpoch=stamp?.worldEpoch
            request.includeInteractions=includeInteractions ? true : nil
        case .worldDelta(let cursor):
            guard cursor?.valid ?? true else { throw NOLifeFailure.invalid }
            request.cursor = cursor
        case .oceanBiomes(let id):
            guard NOOceanBootstrap.oceans.contains(id) else { throw NOLifeFailure.invalid }
            request.oceanId = id
        case .individual(let uuid), .lineage(let uuid):
            guard NOLifeValidation.validID(uuid) else { throw NOLifeFailure.invalid }
            request.uuid = uuid // preserve exact server key casing
        default: break
        }
        return try JSONEncoder().encode(request)
    }
}
