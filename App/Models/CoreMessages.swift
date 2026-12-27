import CaptionFitterCore
import Foundation

/// User-facing wording for what the core package reports. The core package returns
/// structured values and English fallbacks; the sentences shown in the app live here, so
/// every translation is in the app's string catalog.
enum CoreMessages {
    static func text(for warning: AlignmentReport.Warning) -> String {
        switch warning {
        case let .mostLinesUnmatched(doubtful, total):
            return String(localized: "Most subtitles (\(doubtful) of \(total) lines) don't match the audio. The transcript may not match the video, or the wrong language may be selected.")
        case let .someLinesUncertain(doubtful, total):
            return String(localized: "The timing of \(doubtful) of \(total) subtitle lines is uncertain. They're marked in the list; check them one by one.")
        case let .endsEarly(percent):
            return String(localized: "The subtitles end at \(percent)% of the video. The transcript may be incomplete (for example, a repeated section written only once).")
        case let .lyricsLengthMismatch(seconds, likelyDifferentVersion):
            return likelyDifferentVersion
                ? String(localized: "The chosen lyrics differ in length from the video by \(seconds) seconds and may be a different version.")
                : String(localized: "The chosen lyrics differ in length from the video by \(seconds) seconds.")
        }
    }

    /// The message for an error, in the user's language. Errors from the system are
    /// already localized by macOS and pass through unchanged.
    static func message(for error: Error) -> String {
        switch error {
        case let error as AlignerError:
            switch error {
            case .emptyScript: return String(localized: "The transcript is empty.")
            case .noSpeechFound: return String(localized: "No voice was found in this file.")
            }
        case let error as AudioExtractor.ExtractionError:
            switch error {
            case .noAudioTrack: return String(localized: "This file has no audio track.")
            case .unsupportedFormat: return String(localized: "Can't read the audio: the format isn't supported.")
            case .readFailed(let reason?): return String(localized: "Can't read the audio: \(reason)")
            case .readFailed(nil): return String(localized: "Can't read the audio.")
            }
        case let error as SubtitleBurner.BurnError:
            switch error {
            case .noVideoTrack: return String(localized: "This file has no video track, so subtitles can't be burned in.")
            case .cannotExport: return String(localized: "Can't start exporting the video.")
            case .exportFailed(let reason): return String(localized: "Video export failed: \(reason)")
            }
        case let error as LRCLIBClient.ClientError:
            switch error {
            case .badResponse(let code): return String(localized: "The lyrics database returned an error (HTTP \(code)).")
            }
        case let error as OnDeviceTranslator.TranslationError:
            switch error {
            case .declined: return String(localized: "The model on this Mac declined to translate this text. Choose Paste a Translation instead.")
            case .tooLong: return String(localized: "The subtitle lines are too long for the model on this Mac. Choose Paste a Translation instead.")
            case .failed(let reason): return String(localized: "Can't translate the subtitles: \(reason)")
            }
        case let error as MediaCopy.CopyError:
            switch error {
            case .originalChanged: return String(localized: "The file changed while it was being copied. Try again.")
            }
        case let error as ProjectStore.StoreError:
            switch error {
            case .inUse: return String(localized: "Another copy of CaptionFitter is using your projects. Quit it, then try again.")
            case .missing: return String(localized: "The project is no longer there.")
            case .damaged: return String(localized: "The project is damaged.")
            case .newerVersion: return String(localized: "The project was saved by a newer version of CaptionFitter. Update the app to open it.")
            case .unreadable(let reason): return String(localized: "The project can't be read: \(reason)")
            }
        default:
            return error.localizedDescription
        }
    }

    /// Why the subtitles can't be translated on this Mac; nil when they can.
    static func text(for availability: OnDeviceTranslator.Availability) -> String? {
        switch availability {
        case .available:
            return nil
        case .unsupportedDevice:
            return String(localized: "This Mac doesn't support Apple Intelligence. Choose Paste a Translation instead.")
        case .appleIntelligenceOff:
            return String(localized: "Turn on Apple Intelligence in System Settings to translate on this Mac.")
        case .modelNotReady:
            return String(localized: "macOS is still preparing the Apple Intelligence model. Try again later, or choose Paste a Translation.")
        case .unsupportedLanguage(let language):
            return String(localized: "Apple Intelligence doesn't support \(languageName(language)). Choose Paste a Translation instead.")
        }
    }

    /// What a project is called in the list and in the window's title.
    static func name(of info: ProjectInfo?) -> String {
        let untitled = String(localized: "Untitled Project")
        return info?.name(untitled: untitled) ?? untitled
    }

    static func name(of tag: ProjectTag) -> String {
        tag.name ?? defaultName(of: tag)
    }

    /// What a tag is called as long as the user hasn't renamed it.
    static func defaultName(of tag: ProjectTag) -> String {
        switch ProjectTag.BuiltIn(rawValue: tag.id) {
        case .aligning: String(localized: "Aligning", comment: "Tag for a project")
        case .reviewing: String(localized: "Reviewing", comment: "Tag for a project")
        case .translating: String(localized: "Translating", comment: "Tag for a project")
        case .readyToExport: String(localized: "Ready to Export", comment: "Tag for a project")
        case .exported: String(localized: "Exported", comment: "Tag for a project")
        case nil: String(localized: "New Tag", comment: "Name of a tag that was just added")
        }
    }

    /// Language names are shown in their own language, so only "auto" needs translating.
    static func languageName(_ language: SpeechLanguage) -> String {
        language.id == "auto" ? String(localized: "Detect Automatically", comment: "Speech language option") : language.displayName
    }
}
