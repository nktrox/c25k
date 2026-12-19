import StoreKit

/// A quiet, optional "Buy me a coffee" link in Settings › About. Nothing is unlocked by it.
///
/// Shown only to people on the United States App Store: elsewhere App Review Guideline
/// 3.1.1(a) doesn't allow links to ways of paying outside In-App Purchase.
enum CoffeeLink {
    /// The developer's tip page. Set it to nil to hide the link.
    static let page: URL? = URL(string: "https://buymeacoffee.com/drinkcoffeedostuff")

    static func isAllowed(storefront: String?) -> Bool { storefront == "USA" }

    /// The page, if this person may see it.
    static func pageToShow() async -> URL? {
        guard let page else { return nil }
        return isAllowed(storefront: await Storefront.current?.countryCode) ? page : nil
    }
}
