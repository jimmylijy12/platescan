import Foundation
import SwiftData

@Model
final class FoodEntry {
    var name: String
    var calories: Int
    var proteinGrams: Int
    var carbGrams: Int
    var fatGrams: Int
    /// Extended macros, tracked at the entry level only (not broken down per
    /// ingredient like the four above) — see `AddFoodView.recomputeTotalsFromIngredients()`,
    /// which does not touch these when ingredients are edited.
    var fiberGrams: Int = 0
    var sugarGrams: Int = 0
    var sodiumMg: Int = 0
    /// The quantity and unit the user confirmed when logging. Older entries
    /// migrate to a single generic serving via these defaults.
    var servingQuantity: Double = 1
    var servingUnit: String = "serving"
    /// Identifies remote database results without coupling the model to one
    /// provider. Manual/photo/barcode entries leave these nil or use their
    /// corresponding source label.
    var nutritionSource: String?
    var sourceFoodID: String?
    var loggedAt: Date
    /// Set when logged via "Take Photo" or "Choose Photo" — the captured/picked
    /// photo, compressed for storage.
    var imageData: Data?
    /// Set when logged via barcode scan — the product's reference image from
    /// Open Food Facts, loaded remotely rather than stored locally.
    var imageURL: String?
    /// Detected by the AI photo scan (empty for manual/barcode entries).
    /// Editing an ingredient recomputes `calories`/`proteinGrams`/etc. above
    /// rather than those totals being tracked independently — see
    /// `AddFoodView.recomputeTotalsFromIngredients()`.
    var ingredients: [FoodIngredient] = []

    init(
        name: String,
        calories: Int,
        proteinGrams: Int,
        carbGrams: Int,
        fatGrams: Int,
        fiberGrams: Int = 0,
        sugarGrams: Int = 0,
        sodiumMg: Int = 0,
        servingQuantity: Double = 1,
        servingUnit: String = "serving",
        nutritionSource: String? = nil,
        sourceFoodID: String? = nil,
        loggedAt: Date = Date(),
        imageData: Data? = nil,
        imageURL: String? = nil,
        ingredients: [FoodIngredient] = []
    ) {
        self.name = name
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.carbGrams = carbGrams
        self.fatGrams = fatGrams
        self.fiberGrams = fiberGrams
        self.sugarGrams = sugarGrams
        self.sodiumMg = sodiumMg
        self.servingQuantity = servingQuantity
        self.servingUnit = servingUnit
        self.nutritionSource = nutritionSource
        self.sourceFoodID = sourceFoodID
        self.loggedAt = loggedAt
        self.imageData = imageData
        self.imageURL = imageURL
        self.ingredients = ingredients
    }
}
