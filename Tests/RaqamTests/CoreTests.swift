import Foundation
import Testing
@testable import Raqam

@Test func generationalCacheKeepsAKeyReadBetweenTurnovers() {
    var cache = GenerationalCache<String, Int>(capacity: 4)
    cache.insert(0, for: "hot")
    for n in 1...100 {
        cache.insert(n, for: "cold \(n)")
        #expect(cache["hot"] == 0)
    }
    #expect(cache["cold 1"] == nil)
}

@Test func generationalCacheStaysWithinItsCapacity() {
    var cache = GenerationalCache<Int, Int>(capacity: 6)
    for n in 0..<100 {
        cache.insert(n, for: n)
        #expect(cache.count <= 6)
    }
    #expect(cache[99] == 99)
    #expect(cache[0] == nil)
}

@Test func lruCacheKeepsARoundRobinOfCapacityKeys() {
    var cache = LRUCache<Int, Int>(capacity: 6)
    for n in 0..<6 { cache.insert(n, for: n) }
    for _ in 0..<10 {
        for n in 0..<6 { #expect(cache[n] == n) }
    }
}

@Test func lruCacheDropsTheLeastRecentlyUsedKey() {
    var cache = LRUCache<String, Int>(capacity: 2)
    cache.insert(1, for: "a")
    cache.insert(2, for: "b")
    #expect(cache["a"] == 1)
    cache.insert(3, for: "c")
    #expect(cache["b"] == nil)
    #expect(cache["a"] == 1)
    #expect(cache["c"] == 3)
}

@Test func lruCacheStaysWithinItsCapacity() {
    var cache = LRUCache<Int, Int>(capacity: 6)
    for n in 0..<100 {
        cache.insert(n, for: n)
        #expect(cache.count <= 6)
    }
    #expect(cache[99] == 99)
    #expect(cache[0] == nil)
}

@Test func lruCacheInsertKeepsTheFirstValue() {
    var cache = LRUCache<String, Int>(capacity: 4)
    #expect(cache.insert(1, for: "a") == 1)
    #expect(cache.insert(2, for: "a") == 1)
}

@Test func generationalCacheInsertKeepsTheFirstValue() {
    var cache = GenerationalCache<String, Int>(capacity: 4)
    #expect(cache.insert(1, for: "a") == 1)
    #expect(cache.insert(2, for: "a") == 1)
}

@Test(arguments: StaticResources.languages.sorted())
func wordFilesReadAsTheDecoderReadsThem(_ language: String) throws {
    for name in ["cities", "converters", "functions", "holidays", "words"] {
        let json = try Data(contentsOf: StaticResources.url(name, in: language))
        #expect(StaticResources.wordLists(json) == (try JSONDecoder().decode([String: [String]].self, from: json)), "\(name)")
    }
    #expect(StaticResources.wordLists(Data(#"{"a": ["\u00e9"]}"#.utf8)) == nil)
}
