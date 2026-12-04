import SwiftUI

/// A meeting's time, ticking while it records and standing still while it's paused.
struct RecordingTime: View {
    var recording: Recording

    var body: some View {
        Group {
            if recording.isPaused {
                Text(Self.clock(recording.elapsed(at: .now)))
            } else {
                Text(timerInterval: recording.timerStart ... Date.distantFuture, countsDown: false)
            }
        }
        .font(Theme.detail)
        .monospacedDigit()
    }

    /// "4:05", or "1:02:03" past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(seconds, 0))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}

/// The bars that show Case listening, in amber: they rise as anyone in the meeting talks, and lie flat and grey
/// while it's paused.
struct RecordingBars: View {
    var recording: Recording
    /// How loud the meeting is now; the sample's own level when nil, for pictures.
    var level: Double?

    var body: some View {
        SoundBars(level: recording.isPaused ? 0 : max(level ?? recording.level, 0.12), color: recording.isPaused ? Theme.muted : Theme.accent)
    }
}

/// At rest: the notch with the bars on one side and the time on the other, like a call on a phone.
struct RecordingWings: View {
    var recording: Recording
    var level: Double? = nil
    var notch: CGSize

    static let wing: CGFloat = 56

    var body: some View {
        HStack(spacing: 0) {
            RecordingBars(recording: recording, level: level)
                .frame(width: Self.wing)
            Color.clear.frame(width: notch.width)
            RecordingTime(recording: recording)
                .foregroundStyle(recording.isPaused ? Theme.muted : Theme.ink)
                .frame(width: Self.wing)
        }
        .frame(height: notch.height)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(recording.isPaused ? "Meeting notes paused" : "Taking meeting notes")
    }
}

/// Opened by pointing at the notch: what's being recorded, for how long, and the only two things to do about it.
struct RecordingPanel: View {
    var recording: Recording
    var level: Double? = nil
    var onPause: () -> Void
    var onResume: () -> Void
    var onStop: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                RecordingBars(recording: recording, level: level)
                Text(recording.place).font(Theme.title).foregroundStyle(Theme.ink).lineLimit(1)
                if recording.isPaused {
                    Text("Paused").font(Theme.detail).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 12)
                RecordingTime(recording: recording).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                if recording.isPaused {
                    Button(action: onResume) { Label("Resume", systemImage: "play.fill") }.buttonStyle(.ghost)
                } else {
                    Button(action: onPause) { Label("Pause", systemImage: "pause.fill") }.buttonStyle(.ghost)
                }
                Button(action: onStop) { Label("Stop", systemImage: "stop.fill") }.buttonStyle(.ghost)
            }
            .labelStyle(.titleAndIcon)
        }
    }
}

/// Above anything else the notch shows, so a chat never hides that a meeting's being recorded.
struct RecordingRow: View {
    var recording: Recording
    var level: Double? = nil
    var onPause: () -> Void
    var onResume: () -> Void
    var onStop: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            RecordingBars(recording: recording, level: level).scaleEffect(0.8)
            Text(recording.isPaused ? "\(recording.place) · Paused" : recording.place)
                .font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 8)
            RecordingTime(recording: recording).foregroundStyle(Theme.muted)
            Button(action: recording.isPaused ? onResume : onPause) {
                Image(systemName: recording.isPaused ? "play.fill" : "pause.fill")
            }
            .help(recording.isPaused ? "Resume" : "Pause")
            Button(action: onStop) { Image(systemName: "stop.fill") }
                .help("Stop")
        }
        .buttonStyle(.plain)
        .font(.system(size: 10))
        .foregroundStyle(Theme.muted)
    }
}

// MARK: Before and after

/// A call has started: Case asks before it takes notes. Goes away by itself if it's not answered.
public struct MeetingOffer: Equatable {
    /// "Google Meet", "Zoom".
    public var app: String

    public init(app: String) {
        self.app = app
    }
}

/// The offer as wings: nothing opens. The question on the left of the notch; Not now and Take notes side by side on
/// the right, against its outer edge. Both wings are as wide, so the notch stays centred.
struct MeetingOfferWings: View {
    var offer: MeetingOffer
    var notch: CGSize
    var onTake: () -> Void = {}
    var onDismiss: () -> Void = {}

    /// Each side of the notch, so the whole thing is as wide as the notch is when it opens.
    private var wing: CGFloat { max((Theme.width - notch.width) / 2, 0) }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                SoundBars(level: 0.5, color: Theme.accent)
                Text("Take notes for this \(Recording.call(offer.app))?")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.leading, 14)
            .frame(width: wing, alignment: .leading)
            Color.clear.frame(width: notch.width)
            OfferButtons(onTake: onTake, onDismiss: onDismiss)
                .padding(.trailing, 6)
                .frame(width: wing, alignment: .trailing)
        }
        .frame(height: notch.height)
    }
}

/// Not now and Take notes, side by side.
struct OfferButtons: View {
    var onTake: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onDismiss) {
                Text("Not now")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.line))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: onTake) {
                Text("Take notes")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// The offer above a chat, when the notch is already open.
struct OfferRow: View {
    var offer: MeetingOffer
    var onTake: () -> Void
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            SoundBars(level: 0.5, color: Theme.accent).scaleEffect(0.8)
            Text("Take notes for this \(Recording.call(offer.app))?")
                .font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 8)
            OfferButtons(onTake: onTake, onDismiss: onDismiss)
        }
    }
}

/// The meeting's over and Case is writing its notes, which takes Claude a few seconds.
struct MeetingWritingView: View {
    var minutes: Int

    var body: some View {
        HStack(spacing: 10) {
            StatusDot(color: Theme.accent, pulsing: true)
            Text("Writing notes from your transcript…").font(Theme.title).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text("\(minutes) min").font(Theme.detail).foregroundStyle(Theme.faint)
        }
    }
}

/// A meeting that's over, in the notch: its notes being written, then ready.
public enum MeetingNotesCard: Equatable {
    case writing(minutes: Int)
    case ready(MeetingDone)
}

/// The notes are written: a preview of them, with the way to open them. What to do next is on the Meetings page.
public struct MeetingDone: Equatable {
    /// The meeting's, for Open notes.
    public var id: String
    public var title: String
    public var app: String
    public var minutes: Int
    public var summary: String

    public init(id: String, title: String, app: String, minutes: Int, summary: String) {
        self.id = id
        self.title = title
        self.app = app
        self.minutes = minutes
        self.summary = summary
    }

    public static var sample: MeetingDone {
        MeetingDone(id: "sample", title: "PMS login API sync", app: "Google Meet", minutes: 24,
                    summary: "The PMS team sends the login API details by Friday. You'll replace the Supabase login next week, once "
                        + "the keys are in, and Priya checks the cart route migration before Monday.")
    }
}

/// The card itself.
struct MeetingNotesCardView: View {
    var card: MeetingNotesCard
    var onOpen: (String) -> Void

    var body: some View {
        switch card {
        case .writing(let minutes): MeetingWritingView(minutes: minutes)
        case .ready(let done): MeetingDoneView(done: done) { onOpen(done.id) }
        }
    }
}

struct MeetingDoneView: View {
    var done: MeetingDone
    var onOpen: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(done.title).font(Theme.title).foregroundStyle(Theme.ink).lineLimit(1)
                Text("\(done.app) · \(done.minutes) min").font(Theme.detail).foregroundStyle(Theme.faint).lineLimit(1)
                Spacer(minLength: 8)
                Text("Notes ready").font(Theme.detail).foregroundStyle(Theme.accent)
            }
            Text(done.summary)
                .font(Theme.reading)
                .lineSpacing(Theme.readingLineSpacing)
                .foregroundStyle(Theme.readingInk)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(action: onOpen) {
                    HStack(spacing: 5) {
                        Text("Open notes")
                        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
                    }
                }
                .buttonStyle(.primary)
            }
            .padding(.top, 4)
        }
    }
}
