import DesignSystem
import Foundation
import Model

/// What the Live Activity shows, worked out from its attributes and one content-state.
///
/// The views only lay this out. Keeping the decisions here (who appears where, which timers run,
/// what the compact island says) means they're tested without rendering anything, and the widget
/// extension and the app's Live Activity Lab can't disagree.
///
/// Nothing here reads the clock. The system renders a Live Activity once per update and then
/// shows it for minutes or hours, so running timers are handed to `Text(timerInterval:)` and
/// `ProgressView(timerInterval:)`, which tick on the device, rather than worked out here.
public struct LiveActivityPresentation: Hashable, Sendable {
    /// Members on the Lock Screen: a full Plus squad (SPEC.md §1.3).
    public static let lockScreenLimit = LiveActivityLimits.maxMembers
    /// Squadmates in the expanded island's bottom row: four across, evenly spaced. `primary`
    /// already sits beside the camera in the leading and trailing regions, so isn't one of them.
    public static let expandedLimit = 4

    /// No squad name: the solo layouts, which show `primary` alone.
    public let isSolo: Bool
    /// Everyone in the content-state, `me` first, then in server order (host first). A member id
    /// the server repeated appears once.
    public let members: [Member]
    /// Who the compact, minimal, leading and trailing presentations follow: `me`, or the host
    /// while `me` isn't in the content-state yet (a join the server hasn't pushed). Nil only when
    /// the content-state has no members at all.
    public let primary: Member?
    /// The Lock Screen's squad row: everyone, up to `lockScreenLimit`.
    public let lockScreenMembers: [Member]
    /// The expanded island's row: squadmates other than `primary`, up to `expandedLimit`.
    public let expandedMembers: [Member]
    /// Squadmates left out of `expandedMembers`. The island doesn't squeeze in a "+2" for them:
    /// the Lock Screen shows everyone.
    public let expandedOverflow: Int
    /// Squadmates other than `primary` who are focusing right now: the "+3" in the compact island.
    public let othersFocusing: Int
    /// Everyone focusing right now, `primary` included.
    public let focusingCount: Int
    /// The squad name; for a solo session, what you're doing ("Locked in"). One line wherever
    /// it appears.
    public let headline: String
    /// "2 of 6 locked in" (focusing, of everyone in the content-state: a slipped member is still
    /// in the session but isn't locked in), or "Solo session".
    public let statusLine: String
    /// The right-hand side of the compact island.
    public let compactTrailing: CompactTrailing
    /// VoiceOver's reading of `compactTrailing`. A running countdown also gets the live time as
    /// its accessibility value.
    public let compactTrailingAccessibilityLabel: String
    /// `primary`'s session as a bar, for the solo layouts.
    public let sessionProgress: SessionProgress
    /// The squad pet, when the content-state carries one. It doesn't for a solo session, or for a
    /// squad whose egg hasn't hatched.
    public let pet: Pet?
    /// The buttons under a solo session's timer.
    public let sessionControls: SessionControls
    /// A cheer for you from a squadmate in the room: the content-state's cheer (`c`), when it's
    /// addressed to `me` and whoever sent it is in the content-state. While it's here the compact
    /// island shows its symbol, and the expanded island and the Lock Screen say who sent it.
    ///
    /// Not timed here, like everything else: the room clears `c` about 10 seconds after it
    /// arrives, with a push, and the app's own updates do the same.
    public let cheerForMe: Cheer?

    public init(attributes: LockinAttributes, state: LockinAttributes.ContentState) {
        var seen = Set<String>()
        let members = state.ordered(meFirst: attributes.me)
            .filter { seen.insert($0.i).inserted }
            .map { Member($0, isMe: $0.i == attributes.me) }
        let primary = members.first
        let others = Array(members.dropFirst())
        let othersFocusing = others.filter { $0.state == .focusing }.count
        let focusingCount = members.filter { $0.state == .focusing }.count
        let isSolo = attributes.isSolo

        self.isSolo = isSolo
        self.members = members
        self.primary = primary
        lockScreenMembers = Array(members.prefix(Self.lockScreenLimit))
        expandedMembers = Array(others.prefix(Self.expandedLimit))
        expandedOverflow = max(0, others.count - Self.expandedLimit)
        self.othersFocusing = othersFocusing
        self.focusingCount = focusingCount
        pet = state.p.map(Pet.init)
        sessionProgress = Self.sessionProgress(for: primary)
        sessionControls = isSolo ? Self.soloControls(for: primary) : .hidden
        let cheerForMe = Self.cheer(state.c, for: attributes.me, among: members)
        self.cheerForMe = cheerForMe

        if isSolo {
            headline = Self.soloHeadline(for: primary?.state)
            statusLine = "Solo session"
        } else {
            let squadName = attributes.sq.map(LiveActivityLimits.fittedSquadName) ?? ""
            headline = squadName.isEmpty ? "Your squad" : squadName
            statusLine = "\(focusingCount) of \(members.count) locked in"
        }

        // A cheer for you comes first, for the few seconds the room holds it. "+0" says nothing,
        // so with no squadmate focusing the compact island shows your own time.
        if let cheerForMe {
            compactTrailing = .cheer(cheerForMe)
            compactTrailingAccessibilityLabel = cheerForMe.accessibilityLabel
        } else if !isSolo, othersFocusing > 0 {
            compactTrailing = .squadmates(othersFocusing)
            compactTrailingAccessibilityLabel = Self.squadmatesPhrase(othersFocusing)
        } else if let primary {
            compactTrailing = .countdown(primary.countdown, tone: primary.tone)
            compactTrailingAccessibilityLabel = primary.accessibilityLabel
        } else {
            compactTrailing = .empty
            compactTrailingAccessibilityLabel = ""
        }
    }

    /// The look of a member state. One-to-one, written out so a state added to Model without a
    /// look here fails to compile rather than drawing as something else.
    public static func tone(for state: MemberState) -> LKMemberTone {
        switch state {
        case .focusing: return .focusing
        case .onBreak: return .onBreak
        case .paused: return .paused
        case .done: return .done
        case .left: return .left
        case .slipped: return .slipped
        }
    }
}

// MARK: - Member

extension LiveActivityPresentation {
    /// One squad member as drawn: their Focusling in the pose for their state, a name and a
    /// countdown.
    public struct Member: Hashable, Sendable, Identifiable {
        public let id: String
        /// The display name held to the wire limit, or "Someone" when the server sent none.
        public let name: String
        /// A state from a newer server reads as `.focusing` (see `Member.state` in Model).
        public let state: MemberState
        public let tone: LKMemberTone
        /// Their Focusling's parts. Parts this version can't draw come out as the defaults.
        public let avatar: AvatarCode
        public let isMe: Bool
        public let countdown: Countdown
        /// "Ava, you, focusing" or "Kai, paused, 13 minutes left". A running countdown isn't in
        /// the label: the views give VoiceOver the live time as the value.
        public let accessibilityLabel: String

        public init(_ member: LockinAttributes.ContentState.Member, isMe: Bool) {
            let fitted = LiveActivityLimits.fittedName(member.n)
            let name = fitted.isEmpty ? "Someone" : fitted
            let state = member.state
            let tone = LiveActivityPresentation.tone(for: state)
            let countdown = Countdown(member, tone: tone)

            var label = [name]
            if isMe {
                label.append("you")
            }
            label.append(tone.title.lowercased())
            if let remaining = countdown.frozenRemaining {
                label.append(LiveActivityPresentation.remainingPhrase(remaining))
            }

            id = member.i
            self.name = name
            self.state = state
            self.tone = tone
            avatar = member.avatar
            self.isMe = isMe
            self.countdown = countdown
            accessibilityLabel = label.joined(separator: ", ")
        }
    }

    /// How a member's time is shown.
    public enum Countdown: Hashable, Sendable {
        /// Counting down on the device over `start...end`: `Text(timerInterval:)` ticks with no
        /// pushes. Focusing, on a break, and slipped: a slip doesn't stop the timer, it shows in
        /// the slipped tone for 5 minutes (docs/decisions/0009).
        case running(ClosedRange<Date>)
        /// Frozen at `pausedAt`, which lies inside the range: `Text(timerInterval:pauseTime:)`
        /// shows `end - pausedAt` and stays there.
        case paused(ClosedRange<Date>, pausedAt: Date)
        /// No timer, a word: done and left, and a pause the server sent no time for.
        case text(String)

        init(_ member: LockinAttributes.ContentState.Member, tone: LKMemberTone) {
            let range = member.timerRange
            switch member.state {
            case .focusing, .onBreak, .slipped:
                self = .running(range)
            case .paused:
                if let pausedAt = member.q, pausedAt.isFinite {
                    let date = Date(timeIntervalSince1970: pausedAt)
                    self = .paused(range, pausedAt: min(max(date, range.lowerBound), range.upperBound))
                } else {
                    self = .text(tone.title)
                }
            case .done, .left:
                self = .text(tone.title)
            }
        }

        public var range: ClosedRange<Date>? {
            switch self {
            case .running(let range), .paused(let range, _): return range
            case .text: return nil
            }
        }

        public var pausedAt: Date? {
            guard case .paused(_, let pausedAt) = self else { return nil }
            return pausedAt
        }

        /// The word shown instead of a timer.
        public var staticText: String? {
            guard case .text(let text) = self else { return nil }
            return text
        }

        /// Seconds a paused timer shows. Nil unless paused.
        public var frozenRemaining: TimeInterval? {
            guard case .paused(let range, let pausedAt) = self else { return nil }
            return max(0, range.upperBound.timeIntervalSince(pausedAt))
        }

        /// Whether the timer can show an hour or more ("1:29:59" rather than "24:59").
        public var needsHours: Bool {
            switch self {
            case .running(let range): return range.upperBound.timeIntervalSince(range.lowerBound) >= 3_600
            case .paused: return (frozenRemaining ?? 0) >= 3_600
            case .text: return false
            }
        }

        /// Width to reserve for the timer in a font of `fontSize` points, or nil for a word, which
        /// takes its own width.
        ///
        /// `Text(timerInterval:)` asks for all the width it's offered, which in the compact island
        /// would push the island wide, so timers get a fixed frame sized for their longest
        /// reading. Monospaced digits are about 0.62 em and a colon about 0.32 em, so "24:59" is
        /// about 2.8 em and "1:29:59" about 3.75; the frames round up from there.
        public func reservedWidth(fontSize: CGFloat) -> CGFloat? {
            guard staticText == nil else { return nil }
            return (fontSize * (needsHours ? 4 : 3)).rounded(.up)
        }
    }

    /// The right-hand side of the compact island (SPEC.md §1.3).
    public enum CompactTrailing: Hashable, Sendable {
        /// A cheer for you, as its symbol in its colour, while the room holds it: ahead of either
        /// of the others.
        case cheer(Cheer)
        /// Squadmates focusing right now, as "+3".
        case squadmates(Int)
        /// Your own time: solo, or when no squadmate is focusing.
        case countdown(Countdown, tone: LKMemberTone)
        /// An empty content-state.
        case empty

        /// "+3", a word, or nil for a running or paused timer or a cheer's symbol.
        public var staticText: String? {
            switch self {
            case .squadmates(let count): return "+\(count)"
            case .countdown(let countdown, _): return countdown.staticText
            case .cheer, .empty: return nil
            }
        }
    }

    /// A cheer for you (`cheerForMe`): what it is and who sent it.
    public struct Cheer: Hashable, Sendable {
        /// What was sent. A kind this version doesn't know is sparkles.
        public let kind: CheerKind
        /// Who sent it: their name as the squad row shows it.
        public let senderName: String
        /// "Noor cheered you on": one line, in place of the squad name in the expanded island and
        /// of "4 of 4 locked in" on the Lock Screen and in StandBy.
        public let text: String
        /// "Noor cheered you on, heart".
        public let accessibilityLabel: String

        public init(kind: CheerKind, senderName: String) {
            let text = "\(senderName) cheered you on"
            self.kind = kind
            self.senderName = senderName
            self.text = text
            accessibilityLabel = "\(text), \(kind.title.lowercased())"
        }
    }

    /// A solo session's buttons. Each runs a `LiveActivityIntent` in the app's process
    /// (`SessionIntentBridge`). A squad's buttons (Cheer) arrive with squads in M2.
    public enum SessionControls: Hashable, Sendable {
        /// None: a squad, or a session that's over.
        case hidden
        /// Running, on a break, or slipped (the timer keeps going): Pause and End.
        case pauseAndEnd
        /// Paused: Resume and End.
        case resumeAndEnd
    }

    /// A session as a bar.
    public enum SessionProgress: Hashable, Sendable {
        /// Filling on the device over the range: `ProgressView(timerInterval:countsDown: false)`.
        case live(ClosedRange<Date>)
        /// A fixed fraction, 0...1: paused, or done (1).
        case fixed(Double)
        /// Nothing to show: left, or no member.
        case hidden
    }

    /// The squad pet: drawn by `PetView` from its code and mood, named, and its progress as a bar
    /// (docs/milestones/M5.md).
    public struct Pet: Hashable, Sendable {
        public let code: PetCode
        /// 0 (lowest) to 3 (happiest): `PetMood`.
        public let mood: Int
        /// Progress to the next stage, 0...1.
        public let progress: Double
        /// "Sprout · teen", or "Egg": the species is a surprise until it hatches, though the egg's
        /// colours hint at it. A species this version can't draw keeps its own name here.
        public let title: String
        public let accessibilityLabel: String

        public init(_ pet: LockinAttributes.ContentState.Pet) {
            let code = pet.code
            let feeling = PetMood(level: pet.mood).name

            self.code = code
            mood = pet.mood
            progress = pet.progress
            if code.growth == .egg {
                title = "Egg"
                accessibilityLabel = "Squad pet, egg, \(feeling)"
            } else {
                let species = code.species.prefix(1).uppercased() + String(code.species.dropFirst())
                // Rounded down, so it never says 100 before the pet grows.
                let percent = Int((pet.progress * 100).rounded(.down))
                title = "\(species) · \(code.stageName)"
                accessibilityLabel = "Squad pet, \(code.species), \(code.stageName), \(feeling), "
                    + "\(percent) percent of the way to the next stage"
            }
        }
    }
}

// MARK: - Wording

// English only until the app has a string catalogue, like `LKMemberTone.title`.
extension LiveActivityPresentation {
    /// The solo headline for what you're doing.
    static func soloHeadline(for state: MemberState?) -> String {
        guard let state else { return "Session" }
        switch state {
        case .focusing: return "Locked in"
        case .onBreak: return "On a break"
        case .paused: return "Paused"
        case .done: return "Session done"
        case .left: return "Ended early"
        case .slipped: return "Slipped"
        }
    }

    /// The room's cheer, when it's for `me` from someone else in the content-state. A cheer for
    /// someone else, or from someone the content-state doesn't hold (they left the room, or a push
    /// went missing), shows nothing: there'd be no name to put to it. The server won't let anyone
    /// cheer themselves; a cheer that says so anyway shows nothing either.
    static func cheer(
        _ cheer: LockinAttributes.ContentState.Cheer?,
        for me: String,
        among members: [Member]
    ) -> Cheer? {
        guard let cheer, cheer.t == me, cheer.f != me,
              let sender = members.first(where: { $0.id == cheer.f })
        else { return nil }
        return Cheer(kind: cheer.kind, senderName: sender.name)
    }

    /// "1 squadmate locked in", "3 squadmates locked in".
    static func squadmatesPhrase(_ count: Int) -> String {
        count == 1 ? "1 squadmate locked in" : "\(count) squadmates locked in"
    }

    /// "13 minutes left", "1 hour 5 minutes left", "under a minute left". Whole minutes, rounded
    /// down, like the timer beside it.
    static func remainingPhrase(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 60 else { return "under a minute left" }
        // Held well inside Int's range: a broken end time can be any Double.
        let totalMinutes = Int(min(seconds, 1_000_000_000) / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        var parts: [String] = []
        if hours > 0 {
            parts.append(hours == 1 ? "1 hour" : "\(hours) hours")
        }
        if minutes > 0 {
            parts.append(minutes == 1 ? "1 minute" : "\(minutes) minutes")
        }
        return parts.joined(separator: " ") + " left"
    }

    /// Your own session's buttons: only while there's a timer to pause or resume, and only if the
    /// session is yours (a solo session always is).
    static func soloControls(for member: Member?) -> SessionControls {
        guard let member, member.isMe else { return .hidden }
        switch member.state {
        case .focusing, .onBreak, .slipped: return .pauseAndEnd
        case .paused: return .resumeAndEnd
        case .done, .left: return .hidden
        }
    }

    static func sessionProgress(for member: Member?) -> SessionProgress {
        guard let member else { return .hidden }
        switch member.countdown {
        case .running(let range):
            // A zero-length timer has nothing to fill.
            return range.lowerBound < range.upperBound ? .live(range) : .fixed(1)
        case .paused(let range, let pausedAt):
            let span = range.upperBound.timeIntervalSince(range.lowerBound)
            guard span > 0 else { return .fixed(1) }
            return .fixed(min(max(pausedAt.timeIntervalSince(range.lowerBound) / span, 0), 1))
        case .text:
            return member.state == .done ? .fixed(1) : .hidden
        }
    }
}
