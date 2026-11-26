import Foundation

/// Localized string. Keys are the Russian texts; `en.lproj/Localizable.strings`
/// maps them to English. Arguments fill `%@` placeholders in order.
func L(_ key: String, _ args: CVarArg...) -> String {
    let format = NSLocalizedString(key, comment: "")
    return args.isEmpty ? format : String(format: format, arguments: args)
}
