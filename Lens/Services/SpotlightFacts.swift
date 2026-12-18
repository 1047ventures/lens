import Foundation
import CoreServices

/// Asks the Mac's own search index (Spotlight) what it already knows about the photos on a drive:
/// when each was taken, the camera and GPS. One question for the whole drive answers in a second or
/// two, where opening every file one by one can take half an hour on a big drive.
///
/// Only photos are taken from here. For videos Spotlight keeps the date the file was copied, not
/// when it was filmed, so videos are still opened one by one (that's quick: only their notes are read).
enum SpotlightFacts {
    struct Found {
        var taken: Date?
        var make: String?
        var model: String?
        var lat: Double?
        var lon: Double?
    }

    /// Every photo Spotlight knows under these folders, by path relative to `base`. Empty when the
    /// drive isn't indexed (indexing turned off, or a drive format Spotlight can't search).
    static func photos(base: String, in scopes: [String]) -> [String: Found] {
        guard !scopes.isEmpty else { return [:] }
        let attrs = [kMDItemContentCreationDate, kMDItemAcquisitionMake, kMDItemAcquisitionModel,
                     kMDItemLatitude, kMDItemLongitude] as CFArray
        guard let query = MDQueryCreate(kCFAllocatorDefault, "kMDItemContentTypeTree == \"public.image\"" as CFString, attrs, nil)
        else { return [:] }
        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [:] }
        defer { MDQueryStop(query) }

        // Spotlight may answer with the drive's path under /System/Volumes/Data.
        let root = base.hasSuffix("/") ? base : base + "/"
        let prefixes = [root, "/System/Volumes/Data" + root]
        var out: [String: Found] = [:]
        let count = MDQueryGetResultCount(query)
        out.reserveCapacity(count)
        for i in 0..<count {
            autoreleasepool {
                guard let raw = MDQueryGetResultAtIndex(query, i) else { return }
                let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
                guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
                      let prefix = prefixes.first(where: { path.hasPrefix($0) }) else { return }
                func value(_ name: CFString) -> Any? {
                    guard let p = MDQueryGetAttributeValueOfResultAtIndex(query, name, i) else { return nil }
                    return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
                }
                var found = Found()
                found.taken = value(kMDItemContentCreationDate) as? Date
                found.make = value(kMDItemAcquisitionMake) as? String
                found.model = value(kMDItemAcquisitionModel) as? String
                found.lat = (value(kMDItemLatitude) as? NSNumber)?.doubleValue
                found.lon = (value(kMDItemLongitude) as? NSNumber)?.doubleValue
                out[String(path.dropFirst(prefix.count))] = found
            }
        }
        return out
    }
}
