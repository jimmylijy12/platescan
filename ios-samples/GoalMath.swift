import Foundation

/// Shared calorie/macro derivation, used by both onboarding's goal-speed step
/// and the post-onboarding "Edit Goal" screen so the two stay in sync.
enum GoalMath {
    static func kgPerWeek(weightDeltaKg: Double, months: Int) -> Double {
        let weeks = Double(months) * 4.345
        guard weeks > 0 else { return 0 }
        return weightDeltaKg / weeks
    }

    static func dailyCalorieGoal(currentWeightKg: Double, activityMultiplier: Double, goalSign: Double, kgPerWeek: Double) -> Int {
        let maintenanceCalories = currentWeightKg * 22 * activityMultiplier
        let adjustment = goalSign * kgPerWeek * 7700 / 7
        return max(1200, Int((maintenanceCalories + adjustment).rounded()))
    }

    static func proteinGramsGoal(currentWeightKg: Double, goalSign: Double) -> Int {
        let perKg: Double = goalSign > 0 ? 2.2 : (goalSign < 0 ? 2.0 : 1.8)
        return Int((currentWeightKg * perKg).rounded())
    }

    static func fatGramsGoal(dailyCalorieGoal: Int) -> Int {
        Int((Double(dailyCalorieGoal) * 0.25 / 9).rounded())
    }

    static func carbGramsGoal(dailyCalorieGoal: Int, proteinGramsGoal: Int, fatGramsGoal: Int) -> Int {
        let proteinCalories = Double(proteinGramsGoal) * 4
        let fatCalories = Double(fatGramsGoal) * 9
        let remaining = max(Double(dailyCalorieGoal) - proteinCalories - fatCalories, 0)
        return Int((remaining / 4).rounded())
    }

    static func goalSign(currentWeightKg: Double, goalWeightKg: Double) -> Double {
        if goalWeightKg > currentWeightKg { return 1 }
        if goalWeightKg < currentWeightKg { return -1 }
        return 0
    }

    // Fiber/sugar/sodium have no widely-agreed weight/activity-based formula
    // the way the four macros above do, so these are fixed general-guideline
    // defaults (FDA/WHO-style) rather than computed. Editing weight/activity
    // in "Edit Goal" doesn't touch these — only the dedicated nutrition-goals
    // editor in Settings does.
    static let defaultFiberGramsGoal = 30
    static let defaultSugarGramsGoal = 50
    static let defaultSodiumMgGoal = 2300
}
