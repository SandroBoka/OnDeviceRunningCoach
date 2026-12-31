import Foundation

struct ModelFile: Identifiable, Equatable, Sendable {

    let url: URL
    let bytes: Int64

    var id: String { url.lastPathComponent }

}
