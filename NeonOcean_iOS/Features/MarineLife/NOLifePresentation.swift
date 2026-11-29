import UIKit

@MainActor
enum NOLifePresentation {
    static func behavior(_ raw: String) -> String {
        let key = "life.behavior." + raw
        let name = NOL10n.text(key)
        return name == key ? raw : name
    }
    static func species(_ id: String) -> String {
        if id.hasPrefix("fish_"),let alias = NOChildLibrary.alias(id) { return alias }
        let key = "life.species." + id
        let name = NOL10n.text(key)
        return name == key ? id : name
    }
    static func term(_ domain: String, _ value: String) -> String {
        let key = "life." + domain + "." + value
        let name = NOL10n.text(key)
        return name == key ? value : name
    }
    static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) }
    // Event timestamps are ecology-clock seconds; individual ages are biological seconds.
    static func age(_ value: Double) -> String { number(value) + " " + NOL10n.text("life.simSeconds") }
    static func biologicalAge(_ value: Double) -> String {
        guard value.isFinite,value >= 0 else { return "—" }
        let units: [(Double,String)] = [(31_557_600,"years"),(2_629_800,"months"),(86_400,"days"),(3_600,"hours"),(60,"minutes"),(1,"seconds")]
        let unit = units.first { value >= $0.0 } ?? units[units.count-1]
        return number(value/unit.0) + " " + NOL10n.text("life.ageUnit." + unit.1)
    }
    static func yes(_ value: Bool) -> String { NOL10n.text(value ? "life.yes" : "life.no") }
    static func error(_ error: Error) -> String {
        if let e = error as? NOLifeFailure {
            switch e {
            case .busy: return "device.error.busy"
            case .disconnected: return "device.error.interrupted"
            case .unsupported: return "device.error.unsupported"
            case .snapshotChanged: return "life.snapshotChanged"
            case .invalid: return "device.error.protocol"
            }
        }
        if let e = error as? NOTransactionV1.Failure {
            switch e {
            case .rejected(.busy), .queueFull: return "device.error.busy"
            case .rejected(.invalid), .unsupported: return "device.error.unsupported"
            case .rejected(.io): return "device.error.io"
            case .timedOut, .disconnected: return "device.error.interrupted"
            default: return "device.error.protocol"
            }
        }
        return "device.error.interrupted"
    }
    static func field(_ key: String, _ value: String) -> UILabel {
        NOComponents.label(NOL10n.text(key) + ": " + value, secondary: true)
    }
    static func stamp(_ value: NOLifeStamp) -> String {
        let time = Date(timeIntervalSince1970: value.savedAt)
        let age = Date.now.timeIntervalSince(time)
        let freshness = age < -5 ? "device.freshness.clockMismatch" : age > 30 ? "device.freshness.stale" : "device.freshness.recent"
        return NOL10n.text("device.snapshotID") + ": \(value.id)\n" +
            NOL10n.text("device.savedAt") + ": " + time.formatted(date: .abbreviated, time: .standard) + "\n" +
            NOL10n.text(freshness) + (value.recovered ? "\n" + NOL10n.text("device.recovered") : "")
    }
    static func genome(_ value: NOLifeGenome) -> UIView {
        NOComponents.card([
            NOComponents.label(NOL10n.text("life.genome"), style: .headline),
            field("life.hue", number(value.hue)), field("life.size", number(value.size)),
            field("life.speed", number(value.speed)), field("life.boldness", number(value.boldness)),
            field("life.mutated", yes(value.mutated)),
            NOComponents.label(NOL10n.text("life.simulation"), secondary: true)
        ])
    }
    static func clear(_ stack: UIStackView) {
        for child in stack.arrangedSubviews { stack.removeArrangedSubview(child); child.removeFromSuperview() }
    }
}



/// Bundled, offline snapshot of the Raspberry gameplay graph (not a scientific food web).
/// Source blob: 5e18b4a49e0321e7da23e3ed422bf24154ced0f6; schema 1, revision 1.
/// Do not treat potential edges as observed encounters or apply them to custom pack species.
@MainActor
enum NOLifeRelationships {
    private static let diet: [String:[String]] = [
        "adelie_penguin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "american_lobster": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop"],
        "antarctic_krill": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "antarctic_silverfish": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "antarctic_squid": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "krill", "antarctic_krill", "crystal_krill"],
        "antarctic_toothfish": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "arctic_char": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "arctic_cod": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "arctic_copepod": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "atlantic_bluefin_tuna": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "atlantic_cod": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "atlantic_goliath_grouper": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "atlantic_herring": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "atlantic_mackerel": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "atlantic_sea_scallop": ["zooplankton", "arctic_copepod", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "bearded_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "beluga": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "black_rockfish": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "blue_whale": ["krill", "antarctic_krill", "crystal_krill"],
        "bowhead_whale": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "california_sea_lion": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "california_sheephead": ["crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "sea_urchin", "shrimp", "giant_tiger_prawn", "northern_shrimp"],
        "capelin": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "caribbean_spiny_lobster": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop"],
        "chinstrap_penguin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "chum_salmon": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "clownfish": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "cold_water_coral": ["zooplankton", "arctic_copepod", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "common_octopus": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "neon_fish"],
        "coral": ["zooplankton", "arctic_copepod", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "crab": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop"],
        "crabeater_seal": ["krill", "antarctic_krill", "crystal_krill"],
        "crown_of_thorns": ["coral", "cold_water_coral"],
        "crystal_krill": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "deep_sea_anglerfish": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "deep_sea_brittle_star": [],
        "dolphin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "dugong": ["seagrass"],
        "emperor_penguin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "european_hake": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "garibaldi": ["zooplankton", "arctic_copepod", "seaweed", "kelp"],
        "gentoo_penguin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "giant_clam": ["zooplankton", "arctic_copepod", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "giant_pacific_octopus": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "neon_fish"],
        "giant_squid": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "krill", "antarctic_krill", "crystal_krill"],
        "giant_tiger_prawn": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates", "zooplankton", "arctic_copepod"],
        "giant_trevally": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "gray_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "green_sea_turtle": ["seagrass", "seaweed", "kelp"],
        "greenland_shark": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "seal", "hawaiian_monk_seal", "ringed_seal", "leopard_seal", "crabeater_seal", "california_sea_lion", "gray_seal", "bearded_seal", "harp_seal", "hooded_seal", "weddell_seal", "southern_elephant_seal", "walrus"],
        "haddock": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "harbor_porpoise": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "harp_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "hawaiian_monk_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "hawksbill_turtle": ["sea_anemone", "jellyfish", "moon_jelly"],
        "hermit_crab": ["seaweed", "kelp", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "hooded_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "humpback_whale": ["krill", "antarctic_krill", "crystal_krill", "neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin"],
        "humphead_wrasse": ["crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "sea_urchin", "shrimp", "giant_tiger_prawn", "northern_shrimp"],
        "ice_algae": [],
        "indian_mackerel": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "indian_ocean_bottlenose": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "indian_ocean_humpback_dolphin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "japanese_spider_crab": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop"],
        "jellyfish": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "kelp": [],
        "krill": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "leopard_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill", "emperor_penguin", "adelie_penguin", "chinstrap_penguin", "gentoo_penguin", "crabeater_seal", "weddell_seal", "ringed_seal"],
        "longnose_butterflyfish": ["zooplankton", "arctic_copepod", "seaweed", "kelp"],
        "mackerel_icefish": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "marine_diatoms": [],
        "marine_dinoflagellates": [],
        "moon_jelly": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "moorish_idol": ["zooplankton", "arctic_copepod", "seaweed", "kelp"],
        "narwhal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "neon_fish": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "north_atlantic_right_whale": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "northern_shrimp": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates", "zooplankton", "arctic_copepod"],
        "oceanic_manta": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "octopus": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "neon_fish"],
        "orca": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "seal", "hawaiian_monk_seal", "ringed_seal", "leopard_seal", "crabeater_seal", "california_sea_lion", "gray_seal", "bearded_seal", "harp_seal", "hooded_seal", "weddell_seal", "southern_elephant_seal", "walrus", "emperor_penguin", "adelie_penguin", "chinstrap_penguin", "gentoo_penguin", "blue_whale", "humpback_whale", "sperm_whale", "pilot_whale", "dolphin", "beluga", "bowhead_whale", "north_atlantic_right_whale", "narwhal", "harbor_porpoise", "pacific_white_sided_dolphin", "indian_ocean_humpback_dolphin", "indian_ocean_bottlenose", "shark", "greenland_shark", "tiger_shark", "sea_turtle", "green_sea_turtle", "hawksbill_turtle", "sea_otter"],
        "pacific_bluefin_tuna": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "pacific_halibut": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "pacific_sardine": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "pacific_white_sided_dolphin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "phytoplankton": [],
        "pilot_whale": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "powder_blue_tang": ["seaweed", "kelp", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "queen_angelfish": ["zooplankton", "arctic_copepod", "seaweed", "kelp"],
        "queen_conch": ["seaweed", "kelp", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "reef_manta_ray": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "regal_angelfish": ["zooplankton", "arctic_copepod", "seaweed", "kelp"],
        "ringed_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "sea_anemone": ["shrimp", "giant_tiger_prawn", "northern_shrimp", "zooplankton", "arctic_copepod"],
        "sea_cucumber": [],
        "sea_otter": ["sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_urchin", "starfish"],
        "sea_snail": ["seaweed", "kelp", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "sea_turtle": ["jellyfish", "moon_jelly", "seaweed", "kelp", "seagrass"],
        "sea_urchin": ["seaweed", "kelp", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "seagrass": [],
        "seahorse": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "seaweed": [],
        "seychelles_anemonefish": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "shark": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "seal", "hawaiian_monk_seal", "ringed_seal", "leopard_seal", "crabeater_seal", "california_sea_lion", "gray_seal", "bearded_seal", "harp_seal", "hooded_seal", "weddell_seal", "southern_elephant_seal", "walrus", "green_sea_turtle", "sea_turtle", "hawksbill_turtle"],
        "shorthorn_sculpin": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "shrimp": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates", "zooplankton", "arctic_copepod"],
        "southern_elephant_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "sperm_whale": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid"],
        "squid": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "shrimp", "giant_tiger_prawn", "northern_shrimp", "krill", "antarctic_krill", "crystal_krill"],
        "starfish": ["sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop"],
        "stoplight_parrotfish": ["seaweed", "kelp", "phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"],
        "tiger_shark": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "seal", "hawaiian_monk_seal", "ringed_seal", "leopard_seal", "crabeater_seal", "california_sea_lion", "gray_seal", "bearded_seal", "harp_seal", "hooded_seal", "weddell_seal", "southern_elephant_seal", "walrus", "green_sea_turtle", "sea_turtle", "hawksbill_turtle"],
        "tube_worm": [],
        "walrus": ["sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_urchin", "starfish"],
        "weddell_seal": ["neon_fish", "clownfish", "seychelles_anemonefish", "seahorse", "pacific_sardine", "atlantic_herring", "atlantic_mackerel", "indian_mackerel", "arctic_cod", "antarctic_silverfish", "capelin", "atlantic_cod", "pacific_bluefin_tuna", "atlantic_bluefin_tuna", "atlantic_goliath_grouper", "pacific_halibut", "chum_salmon", "black_rockfish", "haddock", "european_hake", "garibaldi", "california_sheephead", "queen_angelfish", "stoplight_parrotfish", "powder_blue_tang", "regal_angelfish", "moorish_idol", "humphead_wrasse", "giant_trevally", "longnose_butterflyfish", "shorthorn_sculpin", "arctic_char", "antarctic_toothfish", "mackerel_icefish", "wolf_eel", "squid", "giant_squid", "antarctic_squid", "krill", "antarctic_krill", "crystal_krill"],
        "west_indian_ocean_coelacanth": ["squid", "giant_squid", "shrimp", "neon_fish", "deep_sea_anglerfish"],
        "whale_shark": ["zooplankton", "arctic_copepod", "krill", "antarctic_krill", "crystal_krill"],
        "wolf_eel": ["crab", "hermit_crab", "japanese_spider_crab", "american_lobster", "caribbean_spiny_lobster", "sea_snail", "queen_conch", "giant_clam", "atlantic_sea_scallop", "sea_urchin", "shrimp", "giant_tiger_prawn", "northern_shrimp"],
        "zooplankton": ["phytoplankton", "ice_algae", "marine_diatoms", "marine_dinoflagellates"]
    ]
    private static let mutualism: [(String,String)] = [("clownfish", "sea_anemone"), ("seychelles_anemonefish", "sea_anemone")]
    private static let cleaning: [(String,String)] = [("shrimp", "neon_fish"), ("shrimp", "clownfish"), ("shrimp", "seychelles_anemonefish")]
    private static let competition: [(String,String)] = [("sea_urchin", "sea_snail"), ("sea_urchin", "queen_conch"), ("atlantic_cod", "haddock"), ("atlantic_herring", "atlantic_mackerel"), ("powder_blue_tang", "regal_angelfish")]
    private static let defense: [String:[String]] = [
        "humpback_whale": ["orca"],
        "sperm_whale": ["orca"],
        "pilot_whale": ["orca"]
    ]
    private static let predators: [String:[String]] = {
        var reverse: [String:[String]] = [:]
        for (consumer, prey) in diet {
            for id in prey { reverse[id,default:[]].append(consumer) }
        }
        return reverse
    }()
    static func scienceCard(species: String) -> UIView? {
        guard let catalog = NOEducationLibrary.catalog,
              let entry = catalog.entries[species], entry.kind == .species,
              let fact = entry.facts?["diet"], let refs = entry.factSources?["diet"], !refs.isEmpty else { return nil }
        let names = refs.compactMap { catalog.sources[$0] }.map { $0.organization + " · " + $0.title }
        guard names.count == refs.count else { return nil }
        return NOComponents.card([
            NOComponents.label(NOL10n.text("education.separate"),style:.headline),
            NOComponents.label(NOL10n.text("education.field.diet"),style:.headline),
            NOComponents.label(NOEducationLibrary.text(fact)),
            NOComponents.label(NOL10n.text("education.factSources") + ": " + names.joined(separator:"; "),secondary:true)
        ])
    }
    static func simulationCard(species: String) -> UIView? {
        guard let prey = diet[species] else { return nil }
        let lang = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        func t(_ en: String,_ zh: String,_ tw: String) -> String {
            NOEducationCatalog.localized(["en":en,"zh-Hans":zh,"zh-Hant":tw],language:lang)
        }
        func others(_ pairs: [(String,String)]) -> [String] {
            pairs.compactMap { a,b in a == species ? b : (b == species ? a : nil) }
        }
        func names(_ ids: [String]) -> String {
            let values = Set(ids).map { NOLifePresentation.species($0) }.sorted()
            return values.isEmpty ? "—" : values.joined(separator:", ")
        }
        let groups: [(String,[String])] = [
            (t("Potential food","可能的食物","可能的食物"),prey),
            (t("Potential predators","可能的捕食者","可能的捕食者"),predators[species] ?? []),
            (t("Mutualism","互利共生","互利共生"),others(mutualism)),
            (t("Cleaning","清洁关系","清潔關係"),others(cleaning)),
            (t("Competition","竞争关系","競爭關係"),others(competition)),
            (t("Defense against","防御对象","防禦對象"),defense[species] ?? [])
        ]
        var views: [UIView] = [
            NOComponents.label(t("Aquarium model relationships","海洋馆模拟生态关系","海洋館模擬生態關係"),style:.headline),
            NOComponents.label(t("Bundled gameplay possibilities, not live events or verified wild-animal relationships.","内置游戏模型中的可能关系，并非实时事件或已证实的野外生态关系。","內建遊戲模型中的可能關係，並非即時事件或已證實的野外生態關係。"),secondary:true)
        ]
        for (label, ids) in groups where !ids.isEmpty {
            views.append(NOComponents.label(label,style:.headline))
            views.append(NOComponents.label(names(ids)))
        }
        if views.count == 2 {
            views.append(NOComponents.label(t("No listed relationships in this model.","当前模型没有列出相关关系。","目前模型沒有列出相關關係。"),secondary:true))
        }
        return NOComponents.card(views)
    }
}

/// Local encyclopedia; no device connection, remote request or game values required.
@MainActor
enum NOEducationLibrary {
    static let catalog: NOEducationCatalog? = {
        guard let url = Bundle.main.url(forResource:"species_education_v1",withExtension:"json"),
              let visualURL = Bundle.main.url(forResource:"species_visual_v2",withExtension:"json"),
              let bytes = try? Data(contentsOf:url),bytes.count <= 512_000,
              let visualBytes = try? Data(contentsOf:visualURL),visualBytes.count <= 128_000,
              let visuals = try? JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:visualBytes),
              let value = try? JSONDecoder().decode(NOEducationCatalog.self,from:bytes),
              (try? value.validate(expectedIDs:Set(visuals.species.keys))) != nil else { return nil }
        return value
    }()
    static func text(_ value: NOEducationCatalog.Localized) -> String {
        NOEducationCatalog.localized(value,language:Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en")
    }
    static func page(species: String,displayName: String?) -> NOEducationDetailViewController {
        NOEducationDetailViewController(species:species,displayName:displayName)
    }
}
@MainActor
final class NOEducationDetailViewController: NOBaseViewController {
    private let species: String
    private let displayName: String?
    init(species: String,displayName: String? = nil) {
        self.species = species; self.displayName = displayName
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("education.title"))
        heading(displayName ?? NOLifePresentation.species(species),detail:NOL10n.text("education.separate"))
        guard let catalog = NOEducationLibrary.catalog else {
            add(NOComponents.label(NOL10n.text("education.unavailable"),secondary:true)); return
        }
        guard let entry = catalog.entries[species],let group = catalog.groups[entry.group] else {
            add(NOComponents.card([NOComponents.label(NOL10n.text("education.original"),style:.headline),
                                   NOComponents.label(NOL10n.text("education.originalHint"))])); return
        }
        let t = NOEducationLibrary.text
        let scope = entry.kind == .species ? "education.species" : (entry.kind == .group ? "education.group" : "education.pending")
        var overview = [NOComponents.label(NOL10n.text(scope),style:.headline),
                        NOComponents.label(t(group.title))]
        if let scientific = entry.scientificName {
            overview.append(NOComponents.label(scientific,style:.title2))
        }
        if let note = entry.taxonomyNote { overview.append(NOComponents.label(t(note),secondary:true)) }
        add(NOComponents.card(overview))
        if let note = entry.scopeNote {
            add(NOComponents.card([NOComponents.label(NOL10n.text("education.scopeNote"),style:.headline),NOComponents.label(t(note))]))
        }
        add(NOComponents.card([NOComponents.label(NOL10n.text("education.groupFact"),style:.headline),NOComponents.label(t(group.fact))]))
        if entry.kind == .species,let facts = entry.facts {
            var views: [UIView] = []
            for field in NOEducationCatalog.fields {
                views.append(NOComponents.label(NOL10n.text("education.field."+field),style:.headline))
                views.append(NOComponents.label(facts[field].map(t) ?? NOL10n.text("education.unknown"),secondary:facts[field] == nil))
                if let ids = entry.factSources?[field] {
                    let names = ids.compactMap { catalog.sources[$0] }.map { $0.organization + " · " + $0.title }
                    if !names.isEmpty { views.append(NOComponents.label(NOL10n.text("education.factSources") + ": " + names.joined(separator:"; "),secondary:true)) }
                }
            }
            add(NOComponents.card(views))
        }
        var refs = group.sources
        if let source = entry.source { refs.insert(source,at:0) }
        if let tax = entry.taxonomySource { refs.insert(tax,at:0) }
        if let fieldSources = entry.factSources {
            for ids in fieldSources.values { refs.append(contentsOf:ids) }
        }
        var seen = Set<String>()
        var credits: [UIView] = [NOComponents.label(NOL10n.text("education.sources"),style:.headline)]
        for id in refs where seen.insert(id).inserted {
            guard let source = catalog.sources[id],let url = source.safeURL else { continue }
            credits.append(NOComponents.label(source.organization + " · " + source.title))
            credits.append(NOComponents.label(NOL10n.text("education.checked") + ": " + source.checkedAt,secondary:true))
            credits.append(NOComponents.button(NOL10n.text("education.open"),symbol:"arrow.up.right.square") { [weak self] in
                guard let self else { return }
                let alert = UIAlertController(title:NOL10n.text("education.external"),message:url.host,preferredStyle:.alert)
                alert.addAction(UIAlertAction(title:NOL10n.text("ble.cancel"),style:.cancel))
                alert.addAction(UIAlertAction(title:NOL10n.text("common.ok"),style:.default) { _ in UIApplication.shared.open(url) })
                self.present(alert,animated:true)
            })
        }
        credits.append(NOComponents.label(NOL10n.text("education.editorial"),secondary:true))
        add(NOComponents.card(credits))
    }
}
@MainActor
final class NOEducationIndexViewController: NOBaseViewController, UISearchBarDelegate {
    private let search = UISearchBar()
    private let results = UIStackView()
    override func viewDidLoad() {
        super.viewDidLoad()
        titleSet(NOL10n.text("education.title"))
        heading(NOL10n.text("education.title"),detail:NOL10n.text("education.separate"))
        search.placeholder = NOL10n.text("life.search"); search.delegate = self
        add(search); results.axis = .vertical; results.spacing = 8; add(results)
        draw()
    }
    func searchBar(_ searchBar: UISearchBar,textDidChange searchText: String) { draw() }
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }
    private func draw() {
        NOLifePresentation.clear(results)
        guard let catalog = NOEducationLibrary.catalog else {
            results.addArrangedSubview(NOComponents.label(NOL10n.text("education.unavailable"))); return
        }
        let term = (search.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        let ids = catalog.entries.keys.sorted { NOLifePresentation.species($0).localizedStandardCompare(NOLifePresentation.species($1)) == .orderedAscending }
        for id in ids {
            guard let entry = catalog.entries[id],let group = catalog.groups[entry.group] else { continue }
            let name = NOLifePresentation.species(id)
            guard term.isEmpty || [id,name,entry.scientificName ?? "",NOEducationLibrary.text(group.title)].contains(where:{$0.localizedCaseInsensitiveContains(term)}) else { continue }
            let scope = entry.kind == .species ? "education.species" : (entry.kind == .group ? "education.group" : "education.pending")
            results.addArrangedSubview(NOComponents.row(title:name,detail:NOL10n.text(scope),symbol:"book",image:NONeonPreview.thumbnail(species:id,visual:nil)) { [weak self] in
                self?.navigationController?.pushViewController(NOEducationLibrary.page(species:id,displayName:nil),animated:true)
            })
        }
        if results.arrangedSubviews.isEmpty { results.addArrangedSubview(NOComponents.label(NOL10n.text("life.noMatch"))) }
    }
}

/// One shared renderer for creator preview, individual thumbnails and detail animation.
/// All drawings use Godot-exported coordinates; never fetch executable geometry.
@MainActor
enum NONeonPreview {
    static func tint(_ hex: String) -> UIColor {
        let rgb = UInt32(hex.dropFirst(),radix:16) ?? 0
        return UIColor(red:CGFloat((rgb >> 16)&255)/255,green:CGFloat((rgb >> 8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
    }
    private static let poses: NOSharedPoseCatalog? = {
        guard let url = Bundle.main.url(forResource:"creature_poses_v2",withExtension:"json"),
              let data = try? Data(contentsOf:url),data.count <= 2_000_000,
              let value = try? JSONDecoder().decode(NOSharedPoseCatalog.self,from:data),
              (try? value.validate()) != nil else { return nil }
        return value
    }()
    private static let catalog: NOSpeciesVisualCatalog? = {
        guard let url = Bundle.main.url(forResource:"species_visual_v2",withExtension:"json"),
              let data = try? Data(contentsOf:url),data.count <= 128_000,
              let value = try? JSONDecoder().decode(NOSpeciesVisualCatalog.self,from:data),
              (try? value.validate()) != nil else { return nil }
        return value
    }()
    private static let thumbnails: NSCache<NSString,UIImage> = {
        let cache = NSCache<NSString,UIImage>()
        cache.countLimit = 160
        cache.totalCostLimit = 12*1024*1024
        return cache
    }()
    static func resolve(species: String,visual: NOCreatureVisual?) -> NOCreatureVisual? {
        if let visual,(try? visual.validate()) != nil { return visual }
        return catalog?.species[species]?.visual
    }
    static func hasShape(_ shape: String) -> Bool { poses?.shapes[shape] != nil }
    private static func stroke(_ points: [CGPoint],width: CGFloat,color: UIColor) {
        guard let first = points.first,points.count > 1 else { return }
        let p = UIBezierPath(); p.move(to:first)
        for point in points.dropFirst() { p.addLine(to:point) }
        p.lineCapStyle = .round; p.lineJoinStyle = .round
        let layers: [(CGFloat,CGFloat)] = [(3.8,0.10),(2.0,0.24),(1.0,1.0)]
        for (factor,alpha) in layers {
            color.withAlphaComponent(alpha).setStroke()
            p.lineWidth = width*factor; p.stroke()
        }
    }
    static func draw(_ shape: String, phase: Double, body: UIColor, accent: UIColor?, fin: UIColor?, pattern: Int) {
        guard phase.isFinite,let frames = poses?.shapes[shape],frames.count==12 else { return }
        let index = Int((phase.truncatingRemainder(dividingBy:2*Double.pi)/(2*Double.pi)*12).rounded())
        let frame = frames[(index+12)%12]
        for s in frame {
            let color: UIColor
            switch s.layer {
            case "body": color = body
            case "stripe": color = tint("#F4EDFF")
            case "fin": guard let fin else { continue }; color = fin
            case "stripes": guard pattern==1,let accent else { continue }; color = accent
            case "spots": guard pattern==2,let accent else { continue }; color = accent
            default: continue
            }
            stroke(s.points.map { CGPoint(x:$0[0],y:$0[1]) },width:CGFloat(s.width),color:color)
        }
        // Same generic marks as the Pi's vector fallback for advanced pack shapes.
        let authored = ["fish","shark","whale","dolphin","jelly","turtle","clownfish"]
        if !authored.contains(shape),let accent {
            let extent: CGPoint = ["orca","humpback","sperm","pilot"].contains(shape) ? CGPoint(x:38,y:14) : CGPoint(x:24,y:12)
            for i in [-1,0,1] {
                if pattern == 1 {
                    let x = CGFloat(i)*extent.x*0.55
                    stroke([.init(x:x,y:-extent.y),.init(x:x+3,y:0),.init(x:x,y:extent.y)],width:2,color:accent)
                } else if pattern == 2 {
                    let center = CGPoint(x:CGFloat(i)*extent.x*0.65,y:4*CGFloat(i%2))
                    let points = (0...22).map { j in
                        let a = Double(j)*2*Double.pi/22
                        return CGPoint(x:center.x+3*CGFloat(cos(a)),y:center.y+3*CGFloat(sin(a)))
                    }
                    stroke(points,width:1.8,color:accent)
                }
            }
            if shape=="orca",let fin {
                stroke([.init(x:-13,y:20),.init(x:-32,y:36),.init(x:-44,y:26),.init(x:-32,y:17)],width:2.6,color:fin)
            }
        }
    }
    private static func image(_ visual: NOCreatureVisual,size: CGSize,frame: Int,thumbnail: Bool) -> UIImage? {
        guard hasShape(visual.shape) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        return UIGraphicsImageRenderer(size:size,format:format).image { context in
            tint("#031D35").setFill()
            UIBezierPath(roundedRect:CGRect(origin:.zero,size:size),cornerRadius:thumbnail ? 10 : 16).fill()
            let ctx = context.cgContext
            ctx.translateBy(x:size.width/2,y:size.height/2)
            // Fit each species into the card; growth is relative to its own adult geometry.
            // Keep tiny juveniles legible in thumbnails. Not a cross-species size chart.
            let growth = max(thumbnail ? 0.55 : 0.24,min(1.0,visual.growth/1.4))
            let scale = min(size.width,size.height)/208*CGFloat(growth)
            ctx.scaleBy(x:scale,y:scale)
            let appearance = visual.appearance
            let pattern = appearance.map { $0.pattern=="stripes" ? 1 : ($0.pattern=="spots" ? 2 : 0) } ?? 0
            draw(visual.shape,phase:Double(frame)*2*Double.pi/12,body:tint(visual.color),
                 accent:appearance.map{tint($0.accent)},fin:appearance.map{tint($0.finColor)},pattern:pattern)
        }.withRenderingMode(.alwaysOriginal)
    }
    static func thumbnail(species: String,visual: NOCreatureVisual?) -> UIImage? {
        guard var value = resolve(species:species,visual:visual) else { return nil }
        // Quantize growth only for bounded thumbnail reuse.
        let bucket = (value.growth*20).rounded()/20
        value = .init(revision:value.revision,shape:value.shape,color:value.color,scale:value.scale,growth:bucket,appearance:value.appearance)
        let a = value.appearance
        let key = "\(value.shape)|\(value.color)|\(bucket)|\(a?.pattern ?? "")|\(a?.accent ?? "")|\(a?.finColor ?? "")" as NSString
        if let cached = thumbnails.object(forKey:key) { return cached }
        guard let rendered = image(value,size:CGSize(width:84,height:64),frame:0,thumbnail:true) else { return nil }
        thumbnails.setObject(rendered,forKey:key,cost:84*64*4*4)
        return rendered
    }
    static func detail(species: String,visual: NOCreatureVisual?) -> NOAnimatedCreatureImageView? {
        guard let value = resolve(species:species,visual:visual),
              let first = image(value,size:CGSize(width:300,height:170),frame:0,thumbnail:false) else { return nil }
        let view = NOAnimatedCreatureImageView(image:first)
        view.contentMode = .scaleAspectFit
        view.heightAnchor.constraint(equalToConstant:170).isActive = true
        view.isAccessibilityElement = false
        do {
            // Keep one bounded set of frames for this detail, so toggling Reduce
            // Motion can resume without rebuilding or fetching the individual.
            view.animationImages = [first] + (1..<12).compactMap { image(value,size:CGSize(width:300,height:170),frame:$0,thumbnail:false) }
            var rate = 7.0
            if ["whale","orca","turtle","humpback","sperm"].contains(value.shape) { rate = 2.4 }
            if ["shrimp","krill","pilot"].contains(value.shape) { rate = 12 }
            if ["squid","jelly","anemone"].contains(value.shape) { rate = 2 }
            if value.shape=="octopus" { rate = 3 }
            if value.shape=="seaweed" { rate = 1.2 }
            if ["crab","hermit"].contains(value.shape) { rate = 8 }
            view.animationDuration = 2*Double.pi/rate
        }
        return view
    }
}
@MainActor
final class NOAnimatedCreatureImageView: UIImageView {
    private var observing = false
    var previewEnabled = false
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if !observing {
            observing = true
            let center = NotificationCenter.default
            center.addObserver(self,selector:#selector(updateAnimation),name:UIApplication.didBecomeActiveNotification,object:nil)
            center.addObserver(self,selector:#selector(stopPreview),name:UIApplication.willResignActiveNotification,object:nil)
            center.addObserver(self,selector:#selector(updateAnimation),name:UIAccessibility.reduceMotionStatusDidChangeNotification,object:nil)
        }
        updateAnimation()
    }
    @objc func stopPreview() { stopAnimating() }
    @objc func updateAnimation() {
        if previewEnabled,window != nil,UIApplication.shared.applicationState == .active,
           !UIAccessibility.isReduceMotionEnabled,(animationImages?.count ?? 0)>1 {
            if !isAnimating { startAnimating() }
        } else { stopAnimating() }
    }
}
