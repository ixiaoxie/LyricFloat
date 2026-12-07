import Foundation

public struct AlbumArtwork {
    public let album: String
    public let data: Data

    public init(album: String, data: Data) {
        self.album = album
        self.data = data
    }

    public func isStale(_ candidate: Data, forAlbum currentAlbum: String) -> Bool {
        !album.isEmpty && !currentAlbum.isEmpty && album != currentAlbum && candidate == data
    }
}
