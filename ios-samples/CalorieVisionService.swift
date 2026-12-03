import Foundation
import UIKit

struct FoodAnalysisResult: Decodable {
    let name: String
    let calories: Int
    let proteinGrams: Int
    let carbGrams: Int
    let fatGrams: Int
    let fiberGrams: Int
    let sugarGrams: Int
    let sodiumMg: Int
    let ingredients: [FoodIngredient]

    private enum CodingKeys: String, CodingKey {
        case name, calories, proteinGrams, carbGrams, fatGrams, fiberGrams, sugarGrams, sodiumMg, ingredients
    }

    /// A previous version of this type declared `fiberGrams`/`sugarGrams`/
    /// `sodiumMg` as plain required (non-optional, no default) properties,
    /// reasoning that a missing key should surface as a loud decode
    /// failure rather than silently read 0 — on the theory that the
    /// backend's tool schema marks them `required`, so the model would
    /// always include them.
    ///
    /// That assumption was wrong: Anthropic's tool-use `required` list is a
    /// hint to the model, not an enforced/validated schema — confirmed by
    /// directly calling the deployed `analyze-food` function, which
    /// returned a 200 OK response missing exactly these three keys. Every
    /// scan was hard-failing with "Got an unexpected response from the
    /// server" as a result. `name`/`calories`/the three macros/`ingredients`
    /// stay hard-required here — a response missing any of those really is
    /// broken — but the three micronutrients now default to 0 if absent,
    /// same as the barcode-scan path already does at its call site.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        calories = try container.decode(Int.self, forKey: .calories)
        proteinGrams = try container.decode(Int.self, forKey: .proteinGrams)
        carbGrams = try container.decode(Int.self, forKey: .carbGrams)
        fatGrams = try container.decode(Int.self, forKey: .fatGrams)
        ingredients = try container.decode([FoodIngredient].self, forKey: .ingredients)
        fiberGrams = try container.decodeIfPresent(Int.self, forKey: .fiberGrams) ?? 0
        sugarGrams = try container.decodeIfPresent(Int.self, forKey: .sugarGrams) ?? 0
        sodiumMg = try container.decodeIfPresent(Int.self, forKey: .sodiumMg) ?? 0
    }

    /// Kept alongside the custom decoder above — defining `init(from:)`
    /// suppresses Swift's automatic memberwise initializer, but
    /// `BarcodeScanScreen`/`MainTabView` construct this type directly
    /// (not by decoding) and need it back.
    init(
        name: String,
        calories: Int,
        proteinGrams: Int,
        carbGrams: Int,
        fatGrams: Int,
        fiberGrams: Int,
        sugarGrams: Int,
        sodiumMg: Int,
        ingredients: [FoodIngredient]
    ) {
        self.name = name
        self.calories = calories
        self.proteinGrams = proteinGrams
        self.carbGrams = carbGrams
        self.fatGrams = fatGrams
        self.fiberGrams = fiberGrams
        self.sugarGrams = sugarGrams
        self.sodiumMg = sodiumMg
        self.ingredients = ingredients
    }
}

enum VisionServiceError: LocalizedError {
    case invalidImage
    case notConfigured
    case server(String)
    case decoding
    case rateLimited
    case timedOut
    case noConnection

    var errorDescription: String? {
        switch self {
        case .invalidImage: return "Couldn't read that photo. Try another one."
        case .notConfigured: return "The AI scan backend isn't set up yet. Log this one manually for now."
        // The raw server message is kept as the associated value for
        // debugging, but never shown directly — it can be a bare status
        // code or a raw upstream error body, neither of which means
        // anything to a user staring at a failed food scan.
        case .server: return "Something went wrong analyzing that photo. Try again in a moment."
        case .decoding: return "Got an unexpected response from the server."
        case .rateLimited: return "You've hit today's scan limit. Log this one manually, or try again tomorrow."
        case .timedOut: return "This is taking longer than usual. Check your connection and try again."
        case .noConnection: return "No internet connection. Check your connection and try again."
        }
    }
}

/// Talks to the Supabase Edge Function that proxies the vision model call.
/// See `backend/supabase/functions/analyze-food` for the server-side implementation.
enum CalorieVisionService {
    // publishableKey is the client-safe `sb_publishable_...` key from
    // Project Settings > API Keys — never put the secret key here.
    private static let projectRef = "YOUR_SUPABASE_PROJECT_REF"
    private static let publishableKey = "YOUR_SUPABASE_PUBLISHABLE_KEY"

    private static var endpoint: URL? {
        guard projectRef != "YOUR_SUPABASE_PROJECT_REF" else { return nil }
        return URL(string: "https://\(projectRef).supabase.co/functions/v1/analyze-food")
    }

    /// - Parameter correction: Set when re-running analysis from "Fix
    ///   Results" — the user's description of what's wrong with a previous
    ///   estimate, passed back to the model alongside the same photo.
    static func analyze(image: UIImage, correction: String? = nil) async throws -> FoodAnalysisResult {
        guard let endpoint, publishableKey != "YOUR_SUPABASE_PUBLISHABLE_KEY" else {
            throw VisionServiceError.notConfigured
        }
        guard let jpegData = downscaled(image, maxDimension: 1280).jpegData(compressionQuality: 0.6) else {
            throw VisionServiceError.invalidImage
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(publishableKey)", forHTTPHeaderField: "Authorization")
        request.setValue(DeviceIdentifier.current, forHTTPHeaderField: "X-Device-Id")
        // The server retries transient failures internally (up to ~60s
        // worst case across its own attempts) before ever responding —
        // the default 60s URLSession timeout could cut the client off
        // before that finishes, undoing the point of the server retrying.
        request.timeoutInterval = 75

        let base64 = jpegData.base64EncodedString()
        var payload = ["image": "data:image/jpeg;base64,\(base64)"]
        if let correction, !correction.trimmingCharacters(in: .whitespaces).isEmpty {
            payload["correction"] = correction
        }
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let urlError as URLError {
            switch urlError.code {
            case .timedOut:
                throw VisionServiceError.timedOut
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                throw VisionServiceError.noConnection
            default:
                throw VisionServiceError.server(urlError.localizedDescription)
            }
        }

        guard let http = response as? HTTPURLResponse else {
            throw VisionServiceError.server("No response from server")
        }
        if http.statusCode == 429 {
            throw VisionServiceError.rateLimited
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = String(data: data, encoding: .utf8) ?? "Server error (\(http.statusCode))"
            throw VisionServiceError.server(message)
        }

        do {
            return try JSONDecoder().decode(FoodAnalysisResult.self, from: data)
        } catch {
            throw VisionServiceError.decoding
        }
    }

    /// Camera capture is full sensor resolution (12MP+) — far more detail
    /// than a vision model needs to identify a plate of food, but every
    /// extra pixel is upload time the user spends staring at "Analyzing...".
    /// 1280px on the long edge is comfortably above what these models
    /// actually use internally, so this cuts payload size substantially
    /// with no meaningful accuracy cost. No-ops if the image is already
    /// smaller (e.g. picked from Photos rather than the in-app camera).
    private static func downscaled(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let longestSide = max(image.size.width, image.size.height)
        guard longestSide > maxDimension else { return image }
        let scale = maxDimension / longestSide
        let newSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: newSize)) }
    }
}
