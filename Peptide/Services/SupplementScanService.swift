import Foundation
import UIKit

/// Sends one photo of a supplement label to the proxy's `supplement-scan`
/// route and decodes the product and its ingredients. The transport —
/// shared secret, App Attest, retry, status mapping and the JPEG byte
/// budget — is `MealScannerService`'s; only the route and decoding are new.
final class SupplementScanService: Sendable {
    static let shared = SupplementScanService()

    private let transport: MealScannerService

    init(transport: MealScannerService = .shared) {
        self.transport = transport
    }

    enum SupplementScanError: Error, LocalizedError, Equatable {
        case notASupplement
        case nothingReadable

        var errorDescription: String? {
            switch self {
            case .notASupplement:
                String(localized: "That doesn't look like a supplement label. Photograph the side with the ingredients and amounts.")
            case .nothingReadable:
                String(localized: "Couldn't read any ingredients. Try a sharper photo of the supplement facts.")
            }
        }
    }

    func scan(label image: UIImage) async throws -> SupplementLabelEngine.Label {
        let jpeg = try transport.uploadJPEG(image).base64EncodedString()
        let payload: [String: Any] = ["image": jpeg, "locale": MealScannerService.localeIdentifier]
        let data = try await transport.post(payload, toSiblingRoute: "supplement-scan")
        let label: SupplementLabelEngine.Label
        do {
            label = try SupplementLabelEngine.decode(data)
        } catch {
            throw MealScannerService.ScanError.parseFailure
        }
        guard label.isSupplement else { throw SupplementScanError.notASupplement }
        guard !label.ingredients.isEmpty || label.productName != nil else { throw SupplementScanError.nothingReadable }
        return label
    }

    /// User-facing copy. The shared transport's errors talk about meals,
    /// so the ones a label scan can hit are reworded here.
    static func message(for error: Error) -> String {
        switch error as? MealScannerService.ScanError {
        case .rateLimited?:
            return String(localized: "You've used a lot of AI scans recently. Wait a minute and try again — if you've hit today's limit, scanning resets tomorrow.")
        case .imageTooLarge?:
            return String(localized: "That photo is too large to upload. Try again a little further away.")
        case .parseFailure?, .invalidResponse?, .implausibleResult?, .noFoodDetected?:
            return String(localized: "Couldn't read the label. Try again, or add the supplement by name.")
        case .declined?:
            return String(localized: "The scanner couldn't read this label. Try a different photo.")
        case .routeMissing?:
            return String(localized: "Label scanning isn't available on this server yet. Add the supplement by name for now.")
        case .serviceUnavailable?:
            return String(localized: "Label scanning is temporarily unavailable. Try again later, or add the supplement by name.")
        case .offline?:
            return String(localized: "You're offline — label scanning needs an internet connection. Reconnect and try again.")
        case .proxyNotConfigured?, .unauthorised?, .requestFailed?, .scanAllowanceSpent?, .proRequired?:
            return error.localizedDescription
        case nil:
            return error.localizedDescription
        }
    }
}
