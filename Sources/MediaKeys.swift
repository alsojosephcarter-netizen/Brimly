import AppKit

/// The Mac's media keys (play/pause, next, previous). Pressing them controls whatever is playing,
/// in any app (Safari, Chrome, Podcasts…), the same as the keys on the keyboard.
enum MediaKeys {
    enum Key: Int32 { case playPause = 16, next = 17, previous = 18 }

    static func press(_ k: Key) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((k.rawValue << 16) | ((down ? 0xa : 0xb) << 8))
            let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            e?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
