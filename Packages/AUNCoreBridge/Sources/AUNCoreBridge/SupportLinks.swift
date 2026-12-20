import Foundation

/// Public help, contact, privacy, terms and guidelines URLs opened in the browser from Viewer and Studio apps
/// (App Store 1.2, 5.1.1(i); Play UGC and User Data). Always derived from the app's `AppEnvironment` (never
/// silently defaulting to production), whose brand names the pages.
public enum AUNSupportLinks {
    private static func localeSegment(_ language: String) -> String {
        language.lowercased().hasPrefix("ar") ? "ar" : "en"
    }

    public static func help(language: String, environment: AppEnvironment) -> URL {
        url(environment.site.links.help, language)
    }

    public static func contact(language: String, environment: AppEnvironment) -> URL {
        url(environment.site.links.contact, language)
    }

    public static func communityGuidelines(language: String, environment: AppEnvironment) -> URL {
        url(environment.site.links.guidelines, language)
    }

    public static func privacy(language: String, environment: AppEnvironment) -> URL {
        url(environment.site.links.privacy, language)
    }

    public static func terms(language: String, environment: AppEnvironment) -> URL {
        url(environment.site.links.terms, language)
    }

    /// The brand file checks that each link is https with one `{lang}` in its path.
    private static func url(_ link: String, _ language: String) -> URL {
        URL(string: link.replacingOccurrences(of: "{lang}", with: localeSegment(language)))!
    }
}
