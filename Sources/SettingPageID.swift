import Foundation

enum SettingPageID: String, CaseIterable, Identifiable {
    case general
    case engine, microphone, language
    case triggerMode, triggerKeys
    case indicator, captions
    case cleanup, dictionary, characters
    case incremental, clipboard, media, callMute
    case license

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:      return "General"
        case .engine:       return "Engine"
        case .microphone:   return "Microphone"
        case .language:     return "Language"
        case .triggerMode:  return "Trigger mode"
        case .triggerKeys:  return "Trigger keys"
        case .indicator:    return "Indicator"
        case .captions:     return "Captions"
        case .cleanup:      return "Cleanup"
        case .dictionary:   return "Dictionary"
        case .characters:   return "Characters"
        case .incremental:  return "Paste as you speak"
        case .clipboard:    return "Clipboard cycling"
        case .media:        return "Pause media"
        case .callMute:     return "Mute on calls"
        case .license:      return "License"
        }
    }

    var icon: String {
        switch self {
        case .general:      return "power"
        case .engine:       return "cpu"
        case .microphone:   return "mic.fill"
        case .language:     return "globe"
        case .triggerMode:  return "hand.tap.fill"
        case .triggerKeys:  return "keyboard"
        case .indicator:    return "circle.hexagongrid.fill"
        case .captions:     return "captions.bubble.fill"
        case .cleanup:      return "wand.and.stars"
        case .dictionary:   return "character.book.closed.fill"
        case .characters:   return "textformat.abc.dottedunderline"
        case .incremental:  return "text.cursor"
        case .clipboard:    return "doc.on.clipboard.fill"
        case .media:        return "speaker.slash.fill"
        case .callMute:     return "mic.slash.fill"
        case .license:      return "key.fill"
        }
    }
}
