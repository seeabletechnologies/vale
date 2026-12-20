import Foundation

func checkProfiles() throws {
    let suite = "ValeTV.Checks." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let vault = TVVault(store: store)

    // Version 1.3 stored one profile and no list of people.
    var old = TVProfile()
    let first = Entry(show: .tide, ep: Show.tide.first)
    old.record(first, at: 120, total: 300)
    old.saved = [.bunny]
    old.language = "fr"
    old.buffer = 45
    old.server = "http://192.168.2.15:8090"
    old.addons.append(Addon(manifest: "https://example.org/manifest.json", name: "Mine", resources: ["stream"]))
    // Earlier profiles included the now-retired preview flag.
    var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
    legacy["sample"] = true
    let legacyData = try JSONSerialization.data(withJSONObject: legacy)
    store.set(try (legacyData as NSData).compressed(using: .lzfse) as Data, forKey: "ValeTV.Profile.1")
    var (roster, isNew) = vault.open()
    check(isNew && roster.members.count == 1 && roster.shared == old.shared, "upgrade keeps add-ons and server")
    var main = vault.load(roster.main, shared: roster.shared)
    check(
        main.position(first.id) == 120 && main.saved.count == 1 && main.language == "fr" && main.kids == false,
        "upgrade keeps list, history and languages")
    check(!roster.asks, "one unlocked profile opens straight away")

    // People do not share lists or history. They do share add-ons.
    let child = roster.add(name: "  Little   One ", avatar: roster.nextAvatar, kids: true)!
    check(child.name == "Little One" && child.avatar != roster.main.avatar, "tidy names and pick an unused icon")
    check(roster.asks, "two profiles ask who is watching")
    check(vault.save(main, for: roster.main.id, roster: roster), "save the main profile")
    roster.select(child.id)
    var theirs = vault.load(child, shared: roster.shared)
    check(theirs.saved.isEmpty && theirs.history.isEmpty && theirs.language == "en", "a new profile starts empty")
    check(theirs.addons == old.addons && theirs.buffer == 45 && theirs.kids == true, "a new profile can play at once")
    theirs.record(first, at: 40, total: 300)
    theirs.addons.removeLast()
    roster.shared = theirs.shared
    check(vault.save(theirs, for: child.id, roster: roster), "save a second profile")
    let raw = try TVProfile.unpack(store.data(forKey: TVVault.key(child.id))!)
    check(raw.addons.isEmpty && raw.server.isEmpty, "provider links are stored once")
    let again = vault.open()
    check(!again.isNew && again.roster == roster && again.roster.current.id == child.id, "remember who watched last")
    main = vault.load(again.roster.main, shared: again.roster.shared)
    check(main.position(first.id) == 120 && main.addons.count == 2, "separate progress and shared add-ons")

    // Private imports round-trip for primary and secondary profiles without entering household storage.
    var privateRoster = roster
    let adultImporter = privateRoster.add(name: "Owner", avatar: .owl, kids: false)!
    var secondary = vault.load(adultImporter, shared: privateRoster.shared)
    let personal = Addon(manifest: "https://example.org/private-key/manifest.json", name: "Private", resources: ["stream"])
    secondary.importStremio([personal, personal])
    privateRoster.shared = secondary.shared
    check(vault.save(secondary, for: adultImporter.id, roster: privateRoster), "save profile imports")
    let reopened = vault.load(adultImporter, shared: vault.open().roster.shared)
    check(reopened.addons.filter { $0.id == personal.id }.count == 1 && reopened.addons.last?.profileOnly == true,
          "Stremio imports stay with their owner across launches")
    check(!String(decoding: store.data(forKey: TVVault.rosterKey)!, as: UTF8.self).contains("private-key")
          && !vault.load(child, shared: privateRoster.shared).addons.contains { $0.id == personal.id }
          && !vault.load(roster.main, shared: privateRoster.shared).addons.contains { $0.id == personal.id },
          "private URLs never enter the household roster or other TV profiles")
    var primary = main
    primary.importStremio([personal])
    check(primary.shared == main.shared && vault.save(primary, for: roster.main.id, roster: roster)
          && vault.load(roster.main, shared: roster.shared).addons.last?.profileOnly == true,
          "main profile also keeps Stremio add-ons private")
    vault.delete(adultImporter.id)
    check(vault.save(main, for: roster.main.id, roster: roster), "restore the household")

    // Names, limit and deletion.
    check(roster.add(name: " \n ", avatar: .owl, kids: false) == nil, "a profile needs a name")
    check(TVMember.tidy(String(repeating: "x", count: 90)).count == 20, "limit long names")
    let adult = roster.add(name: "Sam", avatar: .owl, kids: false)!
    _ = roster.add(name: "Four", avatar: .cat, kids: false)
    _ = roster.add(name: "Five", avatar: .bear, kids: false)
    check(roster.full && roster.add(name: "Six", avatar: .lion, kids: false) == nil, "five profiles at most")
    check(!roster.canDelete(TVRoster.mainID) && !roster.canDelete(adult.id), "a child cannot delete another profile")
    check(roster.canDelete(child.id), "delete the open profile")
    roster.select(TVRoster.mainID)
    check(roster.canDelete(adult.id) && !roster.canDelete(TVRoster.mainID), "the main profile can delete others")
    var edit = child
    edit.kids = false
    edit.name = " "
    roster.update(edit)
    check(roster.member(child.id) == child, "editing cannot turn off Kids or blank the name")
    roster.select(child.id)
    check(roster.remove(child.id) && roster.current.id == TVRoster.mainID, "deleting falls back to the main profile")
    vault.delete(child.id)
    check(store.data(forKey: TVVault.key(child.id)) == nil, "deleting removes list and history")
    var untouchable = roster
    check(!untouchable.remove(TVRoster.mainID) && untouchable == roster, "the main profile stays")
    vault.delete(TVRoster.mainID)
    check(store.data(forKey: TVVault.key(TVRoster.mainID)) != nil, "never erase the main profile")

    // PINs.
    check(TVLock(pin: "123") == nil && TVLock(pin: "12a4") == nil && TVLock(pin: "١٢٣٤") == nil, "PINs are four digits")
    var lock = TVLock(pin: "0420")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    check(lock.answer("0421", now: now) == .wrong && lock.answer("0420", now: now) == .open, "check a PIN")
    check(!String(decoding: try JSONEncoder().encode(lock), as: UTF8.self).contains("0420"), "a PIN is not stored")
    for _ in 1..<TVLock.tries { _ = lock.answer("9999", now: now) }
    check(lock.answer("9999", now: now) == .wait(30), "pause after repeated misses")
    lock = try JSONDecoder().decode(TVLock.self, from: JSONEncoder().encode(lock))
    check(lock.answer("0420", now: now.addingTimeInterval(10)) == .wait(20), "relaunching does not skip the pause")
    check(lock.answer("0420", now: now.addingTimeInterval(31)) == .open, "try again after the pause")
    _ = { for _ in 0..<TVLock.tries { _ = lock.answer("1111", now: now) } }()
    check(lock.answer("0420", now: now.addingTimeInterval(-90000)) == .open, "a clock change cannot lock you out")
    var owner = roster.main
    owner.lock = lock
    roster.update(owner)
    roster.lockAdds = true
    check(roster.addNeedsPin && roster.asks, "the main PIN can protect Add Profile")
    owner.lock = nil
    roster.update(owner)
    check(!roster.addNeedsPin && !roster.lockAdds, "removing the PIN removes its rule")

    // Damaged or oversized data.
    store.set(Data("{}".utf8), forKey: TVVault.rosterKey)
    check(vault.open().isNew && vault.load(vault.open().roster.main, shared: TVShared()).saved.count == 1,
        "a damaged list of people keeps the main profile's data")
    var big = TVProfile()
    big.saved = (0..<9000).map { Show(id: "tt\($0)", name: UUID().uuidString, summary: UUID().uuidString + UUID().uuidString) }
    let before = store.data(forKey: TVVault.key(adult.id))
    check(!vault.save(big, for: adult.id, roster: roster) && store.data(forKey: TVVault.key(adult.id)) == before,
        "stay inside the storage tvOS allows")

    // Kids.
    func show(_ name: String, _ genres: String..., type: String = "movie") -> Show {
        Show(id: name, name: name, type: type, genres: genres)
    }
    check(TVKids.allows(show("Paddington", "Adventure", "Comedy", "Family")), "Family titles are allowed")
    check(!TVKids.allows(show("Family Guy", "Animation", "Comedy")), "animation alone is not enough")
    check(TVKids.allows(show("Bluey", "Animation", "Short"), inFamilyList: true), "cartoons from the Family list")
    check(!TVKids.allows(show("Dallas", "Drama", "Romance"), inFamilyList: true), "the Family list is still filtered")
    check(!TVKids.allows(show("Unknown")) && !TVKids.allows(show("Scary", "Family", "Horror")), "leave out when unsure")
    check(!TVKids.allows(.tide) && TVKids.sample.name == "Big Buck Bunny", "the thriller preview is not for Kids")
    let rows = TVKids.shelves(
        films: [show("Klaus", "Animation"), show("Elf", "Family"), show("Heist", "Crime")],
        series: [show("Dallas", "Drama")])
    check(rows.map(\.name) == ["Animated Films", "Family Films"] && rows.flatMap(\.shows).count == 2, "Kids rows")
    var kid = TVProfile()
    kid.kids = true
    let magnet = Stream(url: "magnet:?xt=urn:btih:0123456789012345678901234567890123456789", provider: "T")
    check(kid.route == .off && (try? kid.bestSource([magnet])) == nil, "Kids never asks about torrents")
    kid.torrentMode = .local
    check(kid.route == .local, "Kids follows an explicit household choice")
}

func checkShelf() throws {
    checkShelfResume()
    var roster = TVRoster()
    var profile = TVProfile()
    check(TVShelf(profile, roster: roster).items.isEmpty, "nothing watched leaves the Top Shelf picture")
    let tide = Show.tide
    profile.record(Entry(show: tide, ep: tide.episodes[0]), at: 5, total: 20)
    profile.record(Entry(show: tide, ep: tide.episodes[1]), at: 8, total: 20)
    let film = Show(id: "tt1", name: "A Film", poster: "https://example.org/p.jpg", background: "http://example.org/b.jpg")
    profile.record(Entry(show: film, ep: film.first), at: 30, total: 120)
    let done = Show(id: "tt2", name: "Finished")
    profile.record(Entry(show: done, ep: done.first), at: 119, total: 120)
    var shelf = TVShelf(profile, roster: roster)
    check(
        shelf.items.map(\.title) == ["A Film", "Black Tide · S1 E2"],
        "one tile for each unfinished title, newest first")
    check(
        shelf.items.map(\.art) == ["https://example.org/p.jpg", "art3"] && shelf.items[0].progress == 0.25,
        "tiles use secure artwork and show progress")
    check(shelf.heading == "Continue Watching", "one profile needs no name in the heading")
    for n in 0..<14 {
        let show = Show(id: "tt9\(n)", name: "Film \(n)")
        profile.record(Entry(show: show, ep: show.first), at: 30, total: 120)
    }
    check(TVShelf(profile, roster: roster).items.count == 10, "limit the number of tiles")

    let episode = Episode(id: "tt3:1:2&x=é", name: "Two", season: 0, number: 2)
    profile.record(Entry(show: Show(id: "tt3", name: "Extras", type: "series"), ep: episode), at: 30, total: 120)
    let child = roster.add(name: "Mia", avatar: roster.nextAvatar, kids: true)!
    roster.select(child.id)
    shelf = TVShelf(profile, roster: roster)
    check(
        shelf.heading == "Continue Watching for Mia" && shelf.items[0].title == "Extras · Special 2",
        "name the profile when there are several")
    let target = TVShelf.target(shelf.link(shelf.items[0])!)
    check(target?.profile == child.id && target?.id == episode.id, "a tile's link survives unusual characters")
    for bad in ["valetv://resume", "valetv://play?profile=1&id=2", "vale://resume?profile=1&id=2", "valetv://resume?profile=&id=2"] {
        check(TVShelf.target(URL(string: bad)!) == nil, "ignore " + bad)
    }

    var later = shelf
    later.items[0].progress = 0.9
    check(later != shelf && later.sameTiles(as: shelf), "progress alone does not change the tiles")
    var locked = roster.member(child.id)!
    locked.lock = TVLock(pin: "1234")
    roster.update(locked)
    check(TVShelf(profile, roster: roster).items.isEmpty, "a locked profile shows nothing on the Home Screen")

    let suite = "ValeTV.Checks." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    TVShelfStore.write(shelf, store)
    check(TVShelfStore.read(store) == shelf, "the extension reads what Vale wrote")
    store.set(Data("{".utf8), forKey: TVShelf.key)
    check(TVShelfStore.read(store) == nil, "damaged shelf data is ignored")
    let rights = ["Entitlements": ["com.apple.security.application-groups": ["group.example.TEAM"]]]
    let plist = try PropertyListSerialization.data(fromPropertyList: rights, format: .xml, options: 0)
    check(TVShelfStore.groups(plist) == ["group.example.TEAM"], "find a renamed App Group")
    check(TVShelfStore.groups(Data()).isEmpty, "no provisioning profile means no extra groups")
}

private func checkShelfResume() {
    var roster = TVRoster()
    let original = roster.current
    let other = roster.add(name: "Jo", avatar: .owl, kids: false)!
    let episode = Entry(show: .tide, ep: Show.tide.first)
    var active = TVProfile()
    active.record(episode, at: 3, total: 20)
    var destination = TVProfile()
    destination.record(episode, at: 12, total: 20)
    var sender = roster
    sender.select(other.id)
    let tiles = TVShelf(destination, roster: sender)
    let url = tiles.link(tiles.items[0])!
    func resolve() -> (TVMember, Entry)? {
        roster.resumeTarget(url) { $0.id == other.id ? destination : active }
    }
    let valid = resolve()
    check(valid?.0.id == other.id && valid?.1.id == episode.id && roster.current == original,
          "Top Shelf resolves a different viewer without selecting them")
    check(active.position(episode.id) == 3 && destination.position(episode.id) == 12,
          "resolving the same episode preserves independent progress")

    destination.history.removeAll()
    check(resolve() == nil && roster.current == original, "ignore a removed tile even if current viewer has it")
    destination.record(episode, at: 20, total: 20)
    check(resolve() == nil, "ignore a completed episode in old Top Shelf links")
    destination.record(episode, at: 8, total: 20)
    destination.record(episode.next!, at: 4, total: 20)
    check(resolve() == nil, "a superseded episode cannot switch profiles")
    destination.record(episode, at: 8, total: 20)
    for n in 0..<TVShelf.tileLimit {
        let show = Show(id: "shelf-\(n)", name: "Film \(n)")
        destination.record(Entry(show: show, ep: show.first), at: 30, total: 120)
    }
    check(resolve() == nil, "ignore a stale tile outside the current shelf")
    destination.record(episode, at: 8, total: 20)
    var locked = other
    locked.lock = TVLock(pin: "1234")
    roster.update(locked)
    check(roster.resumeTarget(url) { _ in fatalError("read locked history") } == nil,
          "ignore tiles for a newly locked viewer before loading history")
    _ = roster.remove(other.id)
    check(roster.resumeTarget(url) { _ in fatalError("read deleted history") } == nil,
          "ignore a removed profile before loading history")
}
