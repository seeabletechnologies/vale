import SwiftUI

struct TVAvatarTile: View {
    let icon: TVAvatar
    var size: CGFloat = 250
    var focused = false
    var body: some View {
        TVAvatarArt(icon: icon).frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.12))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.12 + 5)
                    .strokeBorder(.white, lineWidth: 6).padding(-10).opacity(focused ? 1 : 0)
            }
    }
}

// The profile screen. Opening, adding and editing happen here, as they do on Netflix.
struct TVWho: View {
    enum Reason: Equatable { case open, edit, add, recover }
    enum Stage: Equatable {
        case pick
        case pin(TVMember, Reason)
        case editor(TVMember?)
    }
    private enum Spot: Hashable {
        case person(String), pencil(String), add
    }
    @EnvironmentObject var app: TVLibrary
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var stage = Stage.pick
    @State private var opening: String?
    @State private var lastSpot: Spot?
    @State private var forgot: TVMember?
    @FocusState private var spot: Spot?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.085), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            switch stage {
            case .pick:
                picker.transition(.opacity)
            case .pin(let person, let reason):
                lockScreen(person, reason).transition(.opacity)
            case .editor(let person):
                TVProfileEditor(person: person) { added in
                    if let added { lastSpot = .person(added) }
                    show(.pick)
                }.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .alert(
            "Forgot your PIN?", isPresented: Binding(get: { forgot != nil }, set: { if !$0 { forgot = nil } }),
            presenting: forgot
        ) { person in
            if person.id != TVRoster.mainID {
                if app.roster.main.lock != nil {
                    Button("Use \(app.roster.main.name)’s PIN") { show(.pin(person, .recover)) }
                } else {
                    Button("Delete \(person.name)", role: .destructive) {
                        app.delete(person.id)
                        show(.pick)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { person in
            if person.id == TVRoster.mainID {
                Text(
                    "Vale has no account, so it can’t reset the main profile’s PIN. Deleting and reinstalling Vale removes the PIN along with every profile."
                )
            } else if app.roster.main.lock != nil {
                Text("\(app.roster.main.name)’s PIN removes the lock from \(person.name).")
            } else {
                Text(
                    "\(app.roster.main.name) has no PIN, so the only way past this lock is to delete \(person.name). Its list, history and settings will be lost."
                )
            }
        }
    }

    private func show(_ next: Stage) {
        withAnimation(.easeInOut(duration: 0.22)) { stage = next }
    }

    // MARK: Who’s watching?

    private var picker: some View {
        VStack(spacing: 0) {
            Text("VALE").font(.system(size: 65, weight: .black).width(.expanded)).tracking(-4)
                .foregroundStyle(Color.vale).padding(.top, 54).opacity(opening == nil ? 1 : 0)
            Spacer()
            Text("Who’s watching?").font(.system(size: 76, weight: .semibold)).padding(.bottom, 64)
                .opacity(opening == nil ? 1 : 0)
            HStack(alignment: .top, spacing: 62) {
                ForEach(app.roster.members) { column($0) }
                if !app.roster.full { addColumn.opacity(opening == nil ? 1 : 0) }
            }
            .focusSection()
            Spacer()
            Spacer().frame(height: 60)
        }
        .frame(maxWidth: .infinity)
        .ignoresSafeArea()
        .defaultFocus($spot, start)
        // The default is ignored when a title page was open underneath, so ask for it as well.
        .onAppear { spot = start }
        .onChange(of: spot) { if let spot { lastSpot = spot } }
        .onExitCommand(perform: app.canReturn && opening == nil ? { app.returnToProfile() } : nil)
        .animation(.easeInOut(duration: 0.3), value: opening)
        .animation(.smooth(duration: 0.18), value: spot)
    }

    // Come back to where the remote was, unless that profile was deleted.
    private var start: Spot {
        switch lastSpot {
        case .person(let id) where app.roster.member(id) != nil: .person(id)
        case .pencil(let id) where app.roster.member(id) != nil: .pencil(id)
        case .add where !app.roster.full: .add
        default: .person(app.member.id)
        }
    }

    private func column(_ person: TVMember) -> some View {
        let focused = spot == .person(person.id)
        let chosen = opening == person.id
        let near = focused || spot == .pencil(person.id)
        return VStack(spacing: 0) {
            Button {
                choose(person)
            } label: {
                TVAvatarTile(icon: person.avatar, focused: focused && opening == nil)
                    .scaleEffect(!reduced && (focused || chosen) ? 1.06 : 1)
            }
            .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($spot, equals: .person(person.id))
            .accessibilityLabel(
                person.name + (person.kids ? ", Kids" : "") + (person.lock != nil ? ", locked" : ""))
            Text(person.name).font(.system(size: 34, weight: near ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.7).frame(height: 42)
                .foregroundStyle(.white.opacity(near ? 1 : 0.72)).padding(.top, 30)
            Group {
                if chosen {
                    ProgressView()
                } else {
                    HStack(spacing: 10) {
                        if person.lock != nil { Image(systemName: "lock.fill") }
                        if person.kids { Text("Kids") }
                    }
                }
            }
            .font(.system(size: 25, weight: .semibold)).foregroundStyle(.white.opacity(0.72))
            .frame(height: 46).padding(.top, 4).accessibilityHidden(true)
            Button {
                show(person.lock == nil ? .editor(person) : .pin(person, .edit))
            } label: {
                Image(systemName: "pencil").font(.system(size: 30, weight: .semibold))
                    .frame(width: 68, height: 68)
                    .foregroundStyle(spot == .pencil(person.id) ? Color.black : .white)
                    .background(
                        spot == .pencil(person.id) ? Color.white : Color(white: 0.17), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(near ? 0.55 : 0.12), lineWidth: 2))
            }
            .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($spot, equals: .pencil(person.id))
            .opacity(opening != nil ? 0 : near ? 1 : 0.5).padding(.top, 14)
            .accessibilityLabel("Edit \(person.name)")
        }
        .frame(width: 250).opacity(opening == nil || chosen ? 1 : 0)
    }

    private var addColumn: some View {
        let focused = spot == .add
        return Button {
            guard opening == nil else { return }
            show(app.roster.addNeedsPin ? .pin(app.roster.main, .add) : .editor(nil))
        } label: {
            VStack(spacing: 30) {
                Image(systemName: "plus").font(.system(size: 84, weight: .medium))
                    .foregroundStyle(focused ? Color.black : .white.opacity(0.85))
                    .frame(width: 250, height: 250)
                    .background(focused ? Color.white : Color(white: 0.17), in: .rect(cornerRadius: 30))
                    .scaleEffect(!reduced && focused ? 1.06 : 1)
                Text("Add Profile").font(.system(size: 34, weight: focused ? .semibold : .medium))
                    .foregroundStyle(.white.opacity(focused ? 1 : 0.72))
            }
        }
        .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($spot, equals: .add).frame(width: 250)
    }

    private func choose(_ person: TVMember) {
        guard opening == nil else { return }
        // Returning to the profile that is already open needs no PIN.
        if person.lock != nil && !(app.canReturn && person.id == app.member.id) {
            show(.pin(person, .open))
        } else {
            open(person)
        }
    }
    private func open(_ person: TVMember) {
        if stage != .pick { show(.pick) }
        opening = person.id
        app.enter(person)
        Task {
            // Hold the icon while Home loads, but never for long.
            try? await Task.sleep(for: .milliseconds(650))
            for _ in 0..<18 where app.loading && app.shelves.isEmpty {
                try? await Task.sleep(for: .milliseconds(100))
            }
            app.reveal()
        }
    }

    // MARK: PIN

    private func lockScreen(_ person: TVMember, _ reason: Reason) -> some View {
        let main = app.roster.main
        let owner = reason == .recover ? main : person
        let title: String =
            switch reason {
            case .open: "Enter your PIN to open this profile"
            case .edit: "Enter your PIN to edit this profile"
            case .add: "Enter \(main.name)’s PIN to add a profile"
            case .recover: "Enter \(main.name)’s PIN to remove the lock from \(person.name)"
            }
        return TVPinPad(
            person: owner, title: title, forgot: reason == .recover ? nil : { forgot = person },
            cancel: { show(.pick) }
        ) { pin in
            let answer = app.unlock(owner.id, pin)
            if answer == .open {
                switch reason {
                case .open: open(person)
                case .edit: show(.editor(app.roster.member(person.id) ?? person))
                case .add: show(.editor(nil))
                case .recover:
                    app.removeLock(person.id)
                    show(.pick)
                }
            }
            return answer
        }
        .id(owner.id + title)
    }
}

// Four boxes and a number pad for the remote.
struct TVPinPad: View {
    let person: TVMember?
    let title: String
    var detail = ""
    var forgot: (() -> Void)?
    let cancel: () -> Void
    let check: (String) -> TVLock.Answer
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var pin = ""
    @State private var message = ""
    @State private var until: Date?
    @State private var left = 0
    @State private var shake = 0.0
    @State private var busy = false
    @FocusState private var key: String?
    private let rows = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "⌫"]]
    private var problem: String {
        left > 0 ? "Too many tries. Try again in \(left) second\(left == 1 ? "" : "s")." : message
    }
    var body: some View {
        HStack(spacing: 130) {
            VStack(alignment: .leading, spacing: 34) {
                if let person { TVAvatarTile(icon: person.avatar, size: 150) }
                Text(title).font(.system(size: 54, weight: .bold)).lineLimit(4).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 24) {
                    ForEach(0..<4, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.13))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18).strokeBorder(
                                    .white.opacity(i == pin.count ? 0.95 : 0.3), lineWidth: i == pin.count ? 4 : 2)
                            }
                            .overlay {
                                if i < pin.count { Circle().fill(.white).frame(width: 24, height: 24) }
                            }
                            .frame(width: 98, height: 116)
                    }
                }
                .modifier(TVShake(amount: shake))
                .accessibilityElement().accessibilityLabel("\(pin.count) of 4 digits entered")
                Text(problem.or(detail)).font(.system(size: 30, weight: .medium)).lineSpacing(5).monospacedDigit()
                    .foregroundStyle(problem.isEmpty ? Color(white: 0.8) : Color(red: 1, green: 0.45, blue: 0.43))
                    .frame(minHeight: 84, alignment: .topLeading)
            }
            .frame(width: 700, alignment: .leading)
            VStack(spacing: 22) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 22) {
                        ForEach(row, id: \.self) { label in
                            if label.isEmpty {
                                Color.clear.frame(width: 118, height: 118)
                            } else {
                                Button {
                                    press(label)
                                } label: {
                                    Group {
                                        if label == "⌫" {
                                            Image(systemName: "delete.left")
                                        } else {
                                            Text(label)
                                        }
                                    }
                                    .font(.system(size: 46, weight: .semibold))
                                    .frame(width: 118, height: 118)
                                    .foregroundStyle(key == label ? Color.black : .white)
                                    .background(key == label ? Color.white : Color(white: 0.15), in: Circle())
                                    .scaleEffect(!reduced && key == label ? 1.07 : 1)
                                }
                                .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($key, equals: label)
                                .accessibilityLabel(label == "⌫" ? "Delete digit" : label)
                            }
                        }
                    }
                }
                HStack(spacing: 22) {
                    Button("Cancel", action: cancel).buttonStyle(TVPill())
                    if let forgot { Button("Forgot PIN?", action: forgot).buttonStyle(TVPill()) }
                }.padding(.top, 18)
            }
            .focusSection()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .defaultFocus($key, "5")
        .onExitCommand(perform: cancel)
        .animation(.smooth(duration: 0.14), value: key)
        // Counts down from the clock, so it stays right after the app was in the background.
        .task(id: until) {
            while let until, !Task.isCancelled, until > .now {
                left = Int(ceil(until.timeIntervalSinceNow))
                try? await Task.sleep(for: .milliseconds(250))
            }
            if !Task.isCancelled { left = 0 }
        }
    }
    private func press(_ label: String) {
        guard !busy, left == 0 else { return }
        if label == "⌫" {
            if !pin.isEmpty { pin.removeLast() }
            return
        }
        message = ""
        pin += label
        guard pin.count == 4 else { return }
        busy = true
        Task {
            // Let the fourth dot appear before the answer.
            try? await Task.sleep(for: .milliseconds(160))
            let answer = check(pin)
            busy = false
            guard answer != .open else { return }
            pin = ""
            switch answer {
            case .wait(let seconds):
                left = seconds
                until = Date.now.addingTimeInterval(Double(seconds))
            default: message = "Incorrect PIN. Try again."
            }
            AccessibilityNotification.Announcement(problem).post()
            if !reduced {
                shake = 0
                withAnimation(.linear(duration: 0.4)) { shake = 1 }
            }
        }
    }
}

private struct TVShake: GeometryEffect {
    var amount: Double
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 18 * sin(amount * .pi * 6) * (1 - amount), y: 0))
    }
}

// MARK: Add and edit

struct TVProfileEditor: View {
    @EnvironmentObject var app: TVLibrary
    let person: TVMember?
    // Passes back the new profile’s ID after adding one.
    let done: (String?) -> Void
    private enum Cover: String, Identifiable {
        case icons, pin, lock
        var id: String { rawValue }
    }
    private enum Field { case name }
    @State private var name = ""
    @State private var avatar = TVAvatar.fox
    @State private var kids = false
    @State private var lock: TVLock?
    @State private var lockAdds = false
    @State private var prefs = TVProfile()
    @State private var loaded = false
    @State private var cover: Cover?
    @State private var confirm = false
    @State private var problem = ""
    @FocusState private var field: Field?
    private var isMain: Bool { person?.id == TVRoster.mainID }
    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 27)).lineSpacing(5).fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Color(white: 0.8)).padding(.horizontal, 12).padding(.bottom, 8)
    }
    var body: some View {
        HStack(alignment: .top, spacing: 110) {
            VStack(alignment: .leading, spacing: 34) {
                Text(person == nil ? "Add Profile" : "Edit Profile").font(.system(size: 68, weight: .bold))
                Button {
                    cover = .icons
                } label: {
                    TVIconButton(icon: avatar)
                }
                .buttonStyle(TVUnstyled()).focusEffectDisabled().accessibilityLabel("Change icon, \(avatar.title)")
                VStack(spacing: 20) {
                    // Down from the icon has to reach Save first, or one press could drop the changes.
                    Button(action: save) { Text("Save").frame(width: 232) }.buttonStyle(TVPill())
                    Button { done(nil) } label: { Text("Cancel").frame(width: 232) }.buttonStyle(TVPill())
                }.padding(.top, 14)
                if !problem.isEmpty {
                    Text(problem).font(.system(size: 30, weight: .medium))
                        .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.43))
                }
            }
            // Fill the height so that Left reaches this column from every row.
            .frame(width: 520, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
            .focusSection()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Name", text: $name).font(.system(size: 33, weight: .medium)).focused($field, equals: .name)
                        .textInputAutocapitalization(.words).autocorrectionDisabled()
                        .onChange(of: name) { problem = "" }
                    if person == nil {
                        TVSwitchRow(title: "Kids", isOn: $kids)
                        note(
                            "Shows only titles tagged as family viewing and hides settings. Vale has no age ratings, so check what younger children watch. This can’t be changed later."
                        )
                    } else {
                        if person?.kids == true { note("This is a Kids profile.") }
                        TVValueRow(
                            label: "Audio language", values: TVLanguages.all, value: $prefs.audio,
                            name: TVLanguages.name)
                        TVValueRow(
                            label: "Subtitle language", values: TVLanguages.all, value: $prefs.language,
                            name: TVLanguages.name)
                        TVValueRow(
                            label: "Subtitle mode", values: SubtitlePolicy.modes, value: $prefs.mode, name: { $0 })
                        TVSwitchRow(title: "Play next episode", isOn: $prefs.autoplay)
                    }
                    Button {
                        cover = lock == nil ? .pin : .lock
                    } label: {
                        HStack(spacing: 20) {
                            Text("Profile Lock")
                            Spacer()
                            Text(lock == nil ? "Off" : "On")
                            Image(systemName: lock == nil ? "lock.open" : "lock.fill")
                        }
                    }.buttonStyle(TVRowStyle()).focusEffectDisabled()
                    if isMain && lock != nil { TVSwitchRow(title: "Require PIN to add profiles", isOn: $lockAdds) }
                    note(
                        isMain
                            ? "\(name.clean.or(app.roster.main.name))’s PIN can also remove other profiles’ locks. Vale can’t reset it if you forget it."
                            : "Ask for a 4-digit PIN before this profile opens.")
                    note("A locked profile’s Continue Watching doesn’t appear on the Home Screen.")
                    if let person, !isMain {
                        if app.roster.canDelete(person.id) {
                            Button("Delete Profile") { confirm = true }.buttonStyle(TVRowStyle()).focusEffectDisabled()
                        } else {
                            note("To delete this profile, first open it or \(app.roster.main.name).")
                        }
                    }
                }.padding(.vertical, 30).padding(.horizontal, 26)
            }
            .scrollIndicators(.hidden).focusSection()
        }
        .padding(.horizontal, 70).padding(.top, 70)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .defaultFocus($field, .name)
        .onExitCommand { done(nil) }
        .onAppear(perform: load)
        .fullScreenCover(item: $cover) { item in
            switch item {
            case .icons:
                TVIconPicker(current: avatar) { avatar = $0 }
            case .pin:
                TVNewPin { lock = $0 }
            case .lock:
                TVChoices(
                    title: "Profile Lock", subtitle: name.clean.or("This profile"), values: ["Keep PIN", "Remove PIN"],
                    current: "Keep PIN", name: { $0 }
                ) {
                    if $0 == "Remove PIN" {
                        lock = nil
                        lockAdds = false
                    }
                }
            }
        }
        .alert("Delete \(person?.name ?? "")?", isPresented: $confirm) {
            Button("Delete", role: .destructive) {
                if let person { app.delete(person.id) }
                done(nil)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes its My List, watch history and settings from this Apple TV.")
        }
    }
    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let person else {
            avatar = app.roster.nextAvatar
            return
        }
        name = person.name
        avatar = person.avatar
        kids = person.kids
        lock = person.lock
        lockAdds = app.roster.lockAdds
        prefs = app.preferences(of: person)
    }
    private func save() {
        let title = TVMember.tidy(name)
        guard !title.isEmpty else {
            problem = "Enter a name."
            return
        }
        if var person {
            person.name = title
            person.avatar = avatar
            person.lock = lock
            app.save(person, preferences: prefs, lockAdds: isMain ? lockAdds : app.roster.lockAdds)
            done(nil)
        } else {
            done(app.add(name: title, avatar: avatar, kids: kids, lock: lock))
        }
    }
}

private struct TVIconButton: View {
    let icon: TVAvatar
    @Environment(\.isFocused) private var focused
    var body: some View {
        VStack(spacing: 26) {
            TVAvatarTile(icon: icon, size: 310, focused: focused)
            Label("Change Icon", systemImage: "pencil").font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white.opacity(focused ? 1 : 0.78))
        }
    }
}

private struct TVIconPicker: View {
    let current: TVAvatar
    let select: (TVAvatar) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var focus: TVAvatar?
    var body: some View {
        VStack(spacing: 48) {
            Text("Choose an icon").font(.system(size: 62, weight: .bold))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(212), spacing: 44), count: 5), spacing: 44) {
                ForEach(TVAvatar.allCases, id: \.self) { icon in
                    Button {
                        select(icon)
                        dismiss()
                    } label: {
                        TVAvatarTile(icon: icon, size: 212, focused: focus == icon)
                            .overlay(alignment: .bottomTrailing) {
                                if icon == current {
                                    Image(systemName: "checkmark.circle.fill").font(.system(size: 42))
                                        .foregroundStyle(.black, .white).padding(12)
                                }
                            }
                            .scaleEffect(!reduced && focus == icon ? 1.06 : 1)
                    }
                    .buttonStyle(TVUnstyled()).focusEffectDisabled().focused($focus, equals: icon)
                    .accessibilityLabel(icon.title).accessibilityAddTraits(icon == current ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.025).ignoresSafeArea())
        .defaultFocus($focus, current)
        .animation(.smooth(duration: 0.16), value: focus)
        .onExitCommand { dismiss() }
    }
}

// Ask twice, because the digits are hidden while they are typed.
private struct TVNewPin: View {
    let save: (TVLock) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var first: String?
    @State private var mismatch = false
    var body: some View {
        TVPinPad(
            person: nil, title: first == nil ? "Create a 4-digit PIN" : "Enter the PIN again",
            detail: mismatch
                ? "Those PINs didn’t match. Start again." : "You’ll enter it with the remote each time you open this profile.",
            cancel: { dismiss() }
        ) { pin in
            if first == nil {
                mismatch = false
                first = pin
            } else if first == pin, let lock = TVLock(pin: pin) {
                save(lock)
                dismiss()
            } else {
                mismatch = true
                first = nil
            }
            return .open
        }
        .id(first == nil)
        .background(Color(white: 0.025).ignoresSafeArea())
    }
}
