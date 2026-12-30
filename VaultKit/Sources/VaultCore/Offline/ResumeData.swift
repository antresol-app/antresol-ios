import Foundation

/// The system's resume data of a stopped download, for going on at another
/// address (home and away), with the token and the network rule of now. The
/// system asks for the rest with the request kept inside the data, whatever
/// it is given beside it; the server's answer to the `Range` and `If-Range` it
/// sends is the same at each of its addresses.
///
/// What is inside is not documented. Data that does not read as expected is
/// left alone (nil), and the transport checks what a task made from it will ask
/// (`asks`) before it uses one: the download then starts from zero.
enum ResumeData {
    private static let root = "NSKeyedArchiveRootObjectKey"
    private static let currentRequest = "NSURLSessionResumeCurrentRequest"
    private static let originalRequest = "NSURLSessionResumeOriginalRequest"
    private static let url = "NSURLSessionDownloadURL"

    /// `data` made to ask as `request` does (`data` itself when it does already).
    static func retargeted(_ data: Data, to request: URLRequest) -> Data? {
        guard let target = request.url, let reader = try? NSKeyedUnarchiver(forReadingFrom: data),
              var info = reader.decodeObject(of: [NSDictionary.self, NSString.self, NSNumber.self, NSData.self, NSDate.self, NSNull.self],
                                             forKey: root) as? [String: Any],
              let original = info[originalRequest] as? Data, info[currentRequest] is Data, info[url] is String
        else { return nil }
        if let made = (try? NSKeyedUnarchiver(forReadingFrom: original))?.decodeObject(of: NSURLRequest.self, forKey: root) as? URLRequest,
           asks(made, as: request) { return data }
        let archived = archive(request as NSURLRequest)
        info[currentRequest] = archived
        info[originalRequest] = archived
        info[url] = target.absoluteString
        return archive(info as NSDictionary)
    }

    /// `made` goes to the address of `request`, with its token, over the networks it allows.
    static func asks(_ made: URLRequest?, as request: URLRequest) -> Bool {
        guard let made else { return false }
        let token = "Authorization"
        return made.url == request.url && made.allowsCellularAccess == request.allowsCellularAccess
            && made.value(forHTTPHeaderField: token) == request.value(forHTTPHeaderField: token)
    }

    /// The system raises an exception, not an error, on data that is no dictionary at all.
    static func isDictionary(_ data: Data) -> Bool {
        (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any]
    }

    private static func archive(_ object: NSObject & NSSecureCoding) -> Data {
        let writer = NSKeyedArchiver(requiringSecureCoding: true)
        writer.encode(object, forKey: root)
        writer.finishEncoding()
        return writer.encodedData
    }
}
