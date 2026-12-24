import Foundation

/// The bundled words and tables: one folder of words per language, and `tables` for what no language changes.
enum StaticResources {
    static let languages: Set<String> = ["de", "en", "es", "fr", "it", "ja", "ko", "ru", "zh-Hans"]

    static let tables = "tables"

    private static let root = Bundle.module.resourceURL!.appendingPathComponent("Resources")
    private static let cache = Mutex<[String: Any]>([:])

    /// A vocabulary language for the current task only, so localized tests do not race over the process-wide override.
    @TaskLocal static var taskLanguage: String?

    /// The language of the words: the task's, or the process's.
    static var vocabularyLanguage: String {
        taskLanguage ?? EngineCustomization.resourceLanguage
    }

    /// English first, then the vocabulary language when it is another.
    static func layers(_ language: String) -> [String] {
        language == "en" ? ["en"] : ["en", language]
    }

    static func language(of locale: Locale) -> String {
        let code = locale.language.languageCode?.identifier ?? "en"
        if code == "zh" { return "zh-Hans" }
        return languages.contains(code) ? code : "en"
    }

    static func url(_ name: String, in folder: String = tables) -> URL {
        root.appendingPathComponent("\(folder)/\(name).json")
    }

    /// Decodes a resource once per process and type.
    static func decode<T: Decodable>(_ type: T.Type, _ name: String, in folder: String = tables) -> T {
        let key = "\(folder)/\(name)/\(T.self)"
        if let cached = cache.withLock({ $0[key] }) as? T { return cached }
        let value = load(type, name, in: folder)
        cache.withLock { $0[key] = value }
        return value
    }

    /// Decodes a resource without keeping it, for a caller that keeps what it builds from it.
    static func load<T: Decodable>(_ type: T.Type, _ name: String, in folder: String = tables) -> T {
        let resourceURL = url(name, in: folder)
        do {
            let data = try Data(contentsOf: resourceURL)
            if T.self == [String: [String]].self, let lists = wordLists(data) as? T { return lists }
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            fatalError("Raqam resource \(resourceURL.path) failed to decode: \(error)")
        }
    }

    /// Reads an object of lists of strings, the shape of most word files, in a fraction of the decoder's time; nil when a string has an escape.
    static func wordLists(_ json: Data) -> [String: [String]]? {
        json.withUnsafeBytes { bytes in
            let quote = UInt8(ascii: "\"")
            var lists: [String: [String]] = [:], key = "", list: [String]?
            var index = 0
            while index < bytes.count {
                switch bytes[index] {
                case quote:
                    let start = index + 1
                    index = start
                    while index < bytes.count, bytes[index] != quote {
                        if bytes[index] == UInt8(ascii: "\\") { return nil }
                        index += 1
                    }
                    let text = String(decoding: bytes[start..<index], as: UTF8.self)
                    if list == nil { key = text } else { list?.append(text) }
                case UInt8(ascii: "["):
                    list = []
                case UInt8(ascii: "]"):
                    lists[key] = list
                    list = nil
                default: break
                }
                index += 1
            }
            return lists
        }
    }
}
