@testable import Peptide

/// The app's `DataStore`, named from a file that doesn't import SwiftData:
/// in a test file that does, SwiftData's own `DataStore` protocol makes
/// the bare name ambiguous in type position.
typealias AppDataStore = DataStore
