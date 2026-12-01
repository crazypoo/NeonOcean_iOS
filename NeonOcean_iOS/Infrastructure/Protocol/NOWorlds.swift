import Foundation

nonisolated enum NOWorlds {
    typealias Config=NOOceanBootstrap.Config
    static func validID(_ id:String)->Bool { id=="legacy" || UUID(uuidString:id)?.uuidString.lowercased()==id }
    struct Entry: Decodable, Sendable {
        let id:String
        let config:Config?
        let population:Int
        let savedAt:Double?
        let mode:String?
        let timeScale:Int?
        let state:String
        var name:String? = nil
    }
    struct Intent: Codable, Equatable, Sendable {
        let op:String
        let requestId:UUID
        let revision:Int
        let config:Config?
        let previewToken:String?
        let worldId:String?
    }
    struct Transition: Decodable, Sendable {
        let command:Intent
        let from:String
        let to:String?
        let state:String
    }
    struct Listing: Decodable, Sendable {
        let schemaVersion:Int
        let revision:Int
        let activeWorldId:String
        let worlds:[Entry]
        let pending:Intent?
        let last:Transition?
        let limit:Int
        var archivedWorlds:[Entry]? = nil
        var archiveLimit:Int? = nil
        var lastMaintenance:Maintenance? = nil
        var busy:Bool { pending != nil || last?.state=="activating" }
        func validate() throws {
            guard schemaVersion==1,(0..<2147483647).contains(revision),limit==8,(1...limit).contains(worlds.count),Set(worlds.map(\.id)).count==worlds.count,worlds.contains(where:{$0.id==activeWorldId}),worlds.contains(where:{$0.id=="legacy"}) else { throw NOSceneFailure.invalid }
            let archives=archivedWorlds ?? []
            guard archives.count <= 24,archiveLimit.map({$0==24}) ?? true,Set(archives.map(\.id)).count==archives.count,archives.allSatisfy({$0.id != "legacy" && $0.state == "archived"}),Set(archives.map(\.id)).isDisjoint(with:Set(worlds.map(\.id))) else { throw NOSceneFailure.invalid }
            for w in worlds+archives {
                guard NOWorlds.validID(w.id),(0...100).contains(w.population),["active","paused","creating","error","archived"].contains(w.state),w.mode.map({NOSceneSchema.modes.contains($0)}) ?? true,w.timeScale.map({(1...365).contains($0)}) ?? true,w.savedAt.map({$0.isFinite && $0>0}) ?? true else { throw NOSceneFailure.invalid }
                if let name=w.name, !NOWorlds.validName(name) { throw NOSceneFailure.invalid }
                if let config=w.config { try config.validate() }
            }
        }
    }
    static func validName(_ name:String)->Bool {
        (1...40).contains(name.unicodeScalars.count) && name==name.trimmingCharacters(in:.whitespacesAndNewlines) && name.rangeOfCharacter(from:.controlCharacters)==nil
    }
    struct Maintenance: Decodable, Sendable {
        let op:String
        let requestId:UUID
        let revision:Int
        let worldId:String
        let name:String?
    }
    struct Preview:Decodable,Sendable {
        let schemaVersion:Int
        let revision:Int
        let config:Config
        let previewToken:String
        let population:[String:Int]
        let count:Int
        let ready:Bool
        var scalePlan:NOOceanBootstrap.ScalePlan? = nil
        func validate(_ expected:Config) throws {
            try config.validate()
            guard schemaVersion==1,(0..<2147483647).contains(revision),config==expected,NOOceanBootstrap.validToken(previewToken),population.count<=64,population.allSatisfy({NOSceneSchema.id($0.key) && (1...20).contains($0.value)}),(0...80).contains(count),population.values.reduce(0,+)==count,(!ready || count>0) else { throw NOSceneFailure.invalid }
            if config.initialCount != nil {
                guard let scalePlan,scalePlan.valid(config:config,count:count,population:population),!ready || scalePlan.ready else { throw NOSceneFailure.invalid }
            } else if scalePlan != nil { throw NOSceneFailure.invalid }
        }
    }
    enum Command:Sendable {
        case preview(Config)
        case create(Config,token:String,request:UUID,revision:Int)
        case switchTo(String,request:UUID,revision:Int)
        case maintain(String,target:String,name:String?,request:UUID,revision:Int)
        var isMutation:Bool { if case .preview=self { return false };return true }
        func encoded() throws -> Data {
            struct Wire:Encodable {
                let op:String
                var config:Config?=nil
                var previewToken:String?=nil
                var requestId:String?=nil
                var revision:Int?=nil
                var worldId:String?=nil
                var name:String?=nil
            }
            let wire:Wire
            switch self {
            case .preview(let c):
                try c.validate();wire = .init(op:"world_preview",config:c)
            case .create(let c,let token,let id,let rev):
                try c.validate()
                guard NOOceanBootstrap.validToken(token),(0..<2147483647).contains(rev) else { throw NOSceneFailure.invalid }
                wire = .init(op:"world_create",config:c,previewToken:token,requestId:id.uuidString.lowercased(),revision:rev)
            case .switchTo(let target,let id,let rev):
                guard NOWorlds.validID(target),(0..<2147483647).contains(rev) else { throw NOSceneFailure.invalid }
                wire = .init(op:"world_switch",requestId:id.uuidString.lowercased(),revision:rev,worldId:target)
            case .maintain(let op,let target,let name,let id,let rev):
                guard ["world_rename","world_archive","world_restore"].contains(op),NOWorlds.validID(target),(0..<2147483647).contains(rev),(op=="world_rename" ? name.map(NOWorlds.validName)==true : name==nil) else { throw NOSceneFailure.invalid }
                wire = .init(op:op,requestId:id.uuidString.lowercased(),revision:rev,worldId:target,name:name)
            }
            return try JSONEncoder().encode(wire)
        }
    }
}
