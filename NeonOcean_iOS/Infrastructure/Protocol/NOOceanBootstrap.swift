import Foundation

nonisolated enum NOOceanBootstrap {
    static let oceans = ["pacific","atlantic","indian","arctic","southern"]
    struct Config: Codable, Equatable, Sendable {
        var catalogVersion=1
        var oceanId: String
        var biomeId: String
        var mode="pet"
        var timeScale=1
        var acceptProvisional=true
        var ventField:Bool? = nil
        func validate() throws {
            guard ventField == nil || (ventField == true && mode == "natural" && ["pacific_deep","atlantic_deep","indian_deep"].contains(biomeId)) else { throw NOSceneFailure.invalid }
            guard catalogVersion==1,NOOceanBootstrap.oceans.contains(oceanId),NOSceneSchema.id(biomeId),biomeId.hasPrefix(oceanId+"_"),NOSceneSchema.modes.contains(mode),(1...365).contains(timeScale),acceptProvisional else { throw NOSceneFailure.invalid }
        }
    }
    struct Ocean: Decodable, Equatable, Sendable {
        let id: String
        let names: [String:String]
        let defaultBiome: String
    }
    struct Catalog: Decodable, Sendable {
        let schemaVersion: Int
        let catalogVersion: Int
        let geometryStatus: String
        let oceans: [Ocean]
        func validate() throws {
            guard schemaVersion==1,catalogVersion==1,oceans.count==5,Set(oceans.map(\.id))==Set(NOOceanBootstrap.oceans),oceans.allSatisfy({NOOceanBootstrap.namesValid($0.names) && NOSceneSchema.id($0.defaultBiome) && $0.defaultBiome.hasPrefix($0.id+"_")}) else { throw NOSceneFailure.invalid }
        }
    }
    struct Runtime: Decodable, Equatable, Sendable {
        let revision:Int
        let ready:Bool
        let model:String
        let surfaceAccess:Bool
        let daySeconds:Int
        let yearSeconds:Int
        let seasonAmplitude:Double
        let marineSnow:Double
        let blockedReason:String?
        var ventFieldAvailable:Bool? = nil
        var valid:Bool { revision==1 && model=="provisional_game_environment" && daySeconds==86400 && yearSeconds==31557600 && (0...1).contains(seasonAmplitude) && (0...1).contains(marineSnow) && (ready ? blockedReason==nil : blockedReason != nil) }
    }
    struct Biome: Decodable, Equatable, Sendable {
        let id: String
        let oceanId: String
        let names: [String:String]
        let habitat: String
        let activation: String
        let seedCapacity: Int
        let requirements: [String]
        var runtime:Runtime? = nil
    }
    struct Biomes: Decodable, Sendable {
        let schemaVersion: Int
        let catalogVersion: Int
        let oceanId: String
        let biomes: [Biome]
        func validate(ocean: Ocean) throws {
            guard schemaVersion==1,catalogVersion==1,oceanId==ocean.id,biomes.count==3,Set(biomes.map(\.id)).count==3,biomes.contains(where:{$0.id==ocean.defaultBiome}),biomes.allSatisfy({$0.oceanId==oceanId && NOSceneSchema.id($0.id) && $0.id.hasPrefix(oceanId+"_") && NOOceanBootstrap.namesValid($0.names) && $0.activation=="catalog_only" && (0...80).contains($0.seedCapacity) &&  $0.requirements.count<=32 && ($0.runtime.map { $0.valid } ?? true)}) else { throw NOSceneFailure.invalid }
        }
    }
    struct Preview: Decodable, Sendable {
        let schemaVersion: Int
        let state: String
        let config: Config
        let previewToken: String
        let population: [String:Int]
        let count: Int
        let ready: Bool
        let provisional: Bool
        let blockedReason: String?
        let requirements: [String]
        func validate(expected: Config,biome: Biome) throws {
            try config.validate()
            guard schemaVersion==1,state=="configuring",config==expected,NOOceanBootstrap.validToken(previewToken),population.count<=64,population.allSatisfy({NOSceneSchema.id($0.key) && (1...20).contains($0.value)}),(0...80).contains(count),population.values.reduce(0,+)==count,count==biome.seedCapacity+(config.ventField == true ? 3 : 0),(config.ventField != true || (biome.runtime?.ventFieldAvailable == true && population["tube_worm"] == 3)),provisional,(!ready || count>0),biome.runtime.map({$0.ready==ready}) ?? true else { throw NOSceneFailure.invalid }
        }
    }
    struct Status: Decodable, Sendable {
        let schemaVersion: Int
        let state: String
        let ownerBound: Bool
        let legacyWorld: Bool?
        let requestId: UUID?
        let config: Config?
        let snapshotId: Int64?
        let error: String?
        func validate() throws {
            guard schemaVersion==1,["uninitialized","paired","generating","running","error"].contains(state) else { throw NOSceneFailure.invalid }
            if state=="generating" || (state=="running" && legacyWorld != true) {
                guard requestId != nil,let config else { throw NOSceneFailure.invalid }
                try config.validate()
            }
            if state=="running" { guard let snapshotId,snapshotId>0 else { throw NOSceneFailure.invalid } }
        }
    }
    struct Pending: Codable, Equatable, Sendable {
        let request: UUID
        let config: Config
    }
    static func validToken(_ value:String)->Bool { value.count==64 && value.allSatisfy { "0123456789abcdef".contains($0) } }
    static func namesValid(_ names:[String:String])->Bool { Set(names.keys)==Set(["en","zh-Hans","zh-Hant"]) && names.values.allSatisfy{(1...100).contains($0.count)} }
    static func encode(config:Config,token:String?,request:UUID?) throws -> Data {
        try config.validate()
        guard (token==nil)==(request==nil),token.map(validToken) ?? true else { throw NOSceneFailure.invalid }
        struct Wire: Encodable { let op:String;let config:Config;let previewToken:String?;let requestId:String? }
        return try JSONEncoder().encode(Wire(op:request==nil ? "bootstrap_preview":"bootstrap_confirm",config:config,previewToken:token,requestId:request?.uuidString.lowercased()))
    }
    // Deliberately coarse, on-device longitude/latitude recommendation, not an
    // IHO boundary or nearest-coast algorithm. Never auto-commit a selection.
    static func recommendations(latitude:Double,longitude:Double)->[String] {
        guard latitude.isFinite,longitude.isFinite,(-90...90).contains(latitude),(-180...180).contains(longitude) else { return [] }
        if latitude >= 67 { return ["arctic"] }
        if latitude <= -60 { return ["southern"] }
        if latitude >= 58 { return ["arctic",longitude < -100 || longitude > 145 ? "pacific":"atlantic"] }
        if latitude <= -50 { return ["southern",longitude > 20 && longitude < 145 ? "indian":(longitude < -70 || longitude > 145 ? "pacific":"atlantic")] }
        if (95...135).contains(longitude) { return ["pacific","indian"] }
        if longitude > 135 || longitude < -100 { return ["pacific"] }
        if (-100 ... -65).contains(longitude) { return ["atlantic","pacific"] }
        if (20...45).contains(longitude) { return ["indian","atlantic"] }
        if longitude > 45 { return ["indian"] }
        return ["atlantic"]
    }
}
