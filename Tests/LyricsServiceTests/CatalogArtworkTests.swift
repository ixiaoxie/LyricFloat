import Foundation
import Testing
@testable import LyricFloat

struct CatalogArtworkTests {
    @Test func matchesArtistVariantWithoutAcceptingAnotherRecording() {
        var track = MusicTrack(id: "1", title: "小宇", artist: "张震岳", album: "OK", duration: 228.002)
        let song = CatalogArtwork.Song(trackName: "小宇", artistName: "張震嶽", collectionName: "OK",
                                       trackTimeMillis: 227493, artworkUrl100: "https://is1-ssl.mzstatic.com/100x100bb.jpg")
        #expect(song.imageURL(for: track) != nil)
        track.album = "ＯＫ "
        #expect(song.imageURL(for: track) != nil)
        track.album = "OK (Live)"
        #expect(song.imageURL(for: track) == nil)
        track.album = "OK"
        track.artist = "其他歌手"
        #expect(song.imageURL(for: track) == nil)
    }

    @Test func matchesTraditionalCatalogNames() {
        let track = MusicTrack(id: "1", title: "淡季动物园", artist: "许光汉", album: "许光汉", duration: 180.102)
        let song = CatalogArtwork.Song(trackName: "淡季動物園", artistName: "許光漢", collectionName: "許光漢",
                                       trackTimeMillis: 180058, artworkUrl100: "https://is1-ssl.mzstatic.com/100x100bb.jpg")
        #expect(song.imageURL(for: track) != nil)
    }

    @Test func matchesOnlyTheExpectedRecording() {
        let track = MusicTrack(id: "1", title: "Song", artist: "Artist", album: "Album", duration: 135)
        func match(title: String = "Song", artist: String = "Artist", album: String = "Album",
                   duration: Double = 135000, host: String = "is1-ssl.mzstatic.com") -> URL? {
            CatalogArtwork.Song(trackName: title, artistName: artist, collectionName: album,
                                trackTimeMillis: duration, artworkUrl100: "https://\(host)/100x100bb.jpg")
                .imageURL(for: track)
        }
        #expect(match(title: "song")?.lastPathComponent == "300x300bb.jpg")
        #expect(match(artist: "Cover Band") == nil)
        #expect(match(album: "Compilation") == nil)
        #expect(match(title: "Song (Live)") == nil)
        #expect(match(duration: 155000) == nil)
        #expect(match(host: "example.com") == nil)
    }
}
