import Foundation

/// One component of a logged food (e.g. "Lettuce", "1.5 cups", 20 cal).
/// Detected by the AI photo scan and editable afterward; edits to an
/// ingredient recompute the parent `FoodEntry`'s totals rather than the
/// totals being tracked independently.
struct FoodIngredient: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var quantity: String
    var calories: Int
    var proteinGrams: Int
    var carbGrams: Int
    var fatGrams: Int

    // `id` is deliberately excluded here: the server never sends one (it's a
    // purely local identity for SwiftUI lists), so a synthesized Decodable
    // conformance that included it would fail to decode every server
    // response with a "missing key" error. Excluding it from CodingKeys
    // means decoding just leaves the default `UUID()` in place.
    enum CodingKeys: String, CodingKey {
        case name, quantity, calories, proteinGrams, carbGrams, fatGrams
    }
}
