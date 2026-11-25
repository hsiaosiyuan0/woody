import Foundation

extension Bundle {
    /// SwiftPM's executable accessor omits Contents/Resources in packaged apps.
    static var woodyResources: Bundle {
        if let url=Bundle.main.resourceURL?.appendingPathComponent("Woody_WoodyApp.bundle"),let bundle=Bundle(url:url) {return bundle}
        return .module
    }
}
