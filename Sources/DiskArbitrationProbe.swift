import DiskArbitration
import Foundation

/// Whole-disk facts from DiskArbitration. Unlike `diskutil info` on a whole disk, this never opens
/// the raw device, so it cannot block on a privacy check or a busy drive.
enum DiskArbitrationProbe {
    static func description(bsdName: String) -> [String: Any] {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, bsdName),
              let description = DADiskCopyDescription(disk) as? [String: Any] else { return [:] }
        return description
    }
}
