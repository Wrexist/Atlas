import Foundation

/// What still decodes of a saved array. An element that no longer does (a
/// field a newer build added, a damaged value) is dropped instead of taking
/// the rest of the store with it. For salvaging a store whose strict decode
/// failed; the unreadable blob is kept aside by the caller.
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element]

    private struct Attempt: Decodable {
        let value: Element?

        init(from decoder: Decoder) throws {
            value = try? Element(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        elements = try decoder.singleValueContainer().decode([Attempt].self).compactMap(\.value)
    }
}
