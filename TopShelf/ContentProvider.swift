import TVServices

final class ContentProvider: TVTopShelfContentProvider {
    // Returning nothing leaves Vale's own Top Shelf picture in place.
    override func loadTopShelfContent() async -> (any TVTopShelfContent)? {
        guard let shelf = TVShelfStore.read(), !shelf.items.isEmpty else { return nil }
        let items = shelf.items.map { item in
            let tile = TVTopShelfSectionedItem(identifier: item.id)
            tile.title = item.title
            tile.imageShape = .hdtv
            tile.playbackProgress = item.progress
            tile.setImageURL(art(item.art), for: [.screenScale1x, .screenScale2x])
            let action = shelf.link(item).map(TVTopShelfAction.init(url:))
            tile.displayAction = action
            tile.playAction = action
            return tile
        }
        let section = TVTopShelfItemCollection(items: items)
        section.title = shelf.heading
        return TVTopShelfSectionedContent(sections: [section])
    }
    private func art(_ name: String) -> URL? {
        name.hasPrefix("https://")
            ? URL(string: name) : Bundle.main.url(forResource: name, withExtension: "jpg")
    }
}
