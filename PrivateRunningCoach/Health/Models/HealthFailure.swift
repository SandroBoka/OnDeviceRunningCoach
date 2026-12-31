import Foundation

enum HealthFailure: String, LocalizedError, Sendable {
    case unavailable = "Could not read the file. Download it fully in Files and try again."
    case unsupported = "Choose an Apple Health export ZIP or an uncompressed HealthData XML file."
    case archive = "The ZIP is incomplete, encrypted, unsafe or damaged. Try a new Apple Health export."
    case ambiguous = "Several possible exports were found. Select a single HealthData XML in Files."
    case unsafe = "This export contains unsupported XML declarations, encoding or unsafe content."
    case malformed = "The XML is incomplete or malformed. Try a fresh export."
    case exportDate = "The export needs one valid ExportDate with a time zone."
    case empty =
        "No supported measurements or workouts were found in this period. Try a longer period or another export."
    case limit = "The export exceeds the supported size, date range or complexity limits."
    case space =
        "There is not enough free storage. Free space for the expanded XML and temporary data, then retry."
    case storage =
        "The local health store could not be opened or saved. Check free space and unlock the device before retrying."
    case memory = "Import stopped because available memory was low. Close other apps and try again."
    case interrupted =
        "Import stopped when the app went into the background. Keep the app open during import."

    var errorDescription: String? { rawValue }

    static func classify(_ error: Error, fallback: Self) -> Self {

        if let failure = error as? Self { return failure }

        let ns = error as NSError

        if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
            || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC))
        {
            return .space
        }

        return fallback
    }
}
