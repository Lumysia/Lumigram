import Foundation
import ImageIO

/// Photos sent as files travel byte for byte, with the location, camera and time
/// details the camera wrote into them. This makes a copy without those details.
public enum LumigramMetadata {
    public static let settingName = "stripFileMetadata"

    private static let types: Set<String> = ["public.jpeg", "public.heic", "public.heif"]

    /// A lossless copy of the JPEG or HEIC photo at `path` without its location and camera
    /// details (JPEG also loses its capture time; ImageIO keeps that in HEIC), or nil when
    /// the setting is off or the file is anything else.
    public static func strippedCopy(ofImageAt path: String) -> String? {
        guard LumigramDefaults.store.object(forKey: LumigramDefaults.key(settingName)) as? Bool ?? true,
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?, types.contains(type) else {
            return nil
        }
        // Dropping the metadata drops the rotation with it, so it is written back.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        let metadata = CGImageMetadataCreateMutable()
        guard let tag = CGImageMetadataTagCreate(kCGImageMetadataNamespaceTIFF, kCGImageMetadataPrefixTIFF, "Orientation" as CFString, .default, orientation as CFNumber),
              CGImageMetadataSetTagWithPath(metadata, nil, "tiff:Orientation" as CFString, tag) else {
            return nil
        }
        let copyPath = NSTemporaryDirectory() + UUID().uuidString
        guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: copyPath) as CFURL, type as CFString, CGImageSourceGetCount(source), nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeGPS: true,
            kCGImageMetadataShouldExcludeXMP: true,
        ]
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil) else {
            try? FileManager.default.removeItem(atPath: copyPath)
            return nil
        }
        return copyPath
    }
}
