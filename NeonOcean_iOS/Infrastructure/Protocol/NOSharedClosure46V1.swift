import Foundation

// English: SHARED closure 4–6 is a bounded, read-only summary; it never grants ecology authority.
// Español: El cierre 4–6 de SHARED es un resumen acotado y de solo lectura; nunca concede autoridad ecológica.
// 中文：SHARED 闭环 4–6 是有界的只读摘要；它永远不会授予生态写入权限。
nonisolated struct NOSharedClosure46V1: Decodable, Equatable, Sendable {
    struct Display: Decodable, Equatable, Sendable {
        let mode: String
        let presented: Bool

        var valid: Bool {
            ["local", "observation", "stitched"].contains(mode) && (!presented || mode == "stitched")
        }
    }

    struct Phone: Decodable, Equatable, Sendable {
        let minimumIOS: Int
        let controlRevision: Int
        let supportsOwnerPause: Bool?
        let supportsBackgroundReadback: Bool?

        var valid: Bool {
            minimumIOS == 17 && controlRevision >= 0
        }
    }

    let version: Int
    let phase: String
    let members: Int
    let live: Int
    let partitioned: Bool
    let rejoined: Bool
    let coordinatorAuthority: Bool
    let ecologyWrites: Bool
    let display: Display?
    let phone: Phone?

    func validate() throws {
        let phases = ["independent", "partitioned", "rejoining", "cohort_ready"]
        guard version == 1, phases.contains(phase), (1...5).contains(members), (0...members).contains(live),
              partitioned == (phase == "partitioned"), rejoined == (phase == "cohort_ready"),
              coordinatorAuthority == false, ecologyWrites == false,
              display?.valid != false, phone?.valid != false,
              display?.mode != "stitched" || phase == "cohort_ready" else {
            throw NOSceneFailure.invalid
        }
    }
}
