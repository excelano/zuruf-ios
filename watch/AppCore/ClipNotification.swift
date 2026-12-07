// ClipNotification.swift
// AppCore
// Author: David M. Anderson
// Built with AI assistance (Claude, Anthropic)

import Foundation
import UserNotifications

enum ClipNotification {
    static let category = "clip"
    static let replyAction = "reply"
    static let playAutomaticallyKey = "playAutomatically"
    private static let playAutomaticallyChangedAtKey = "playAutomaticallyChangedAt"
    private static let autoplayedKey = "autoplayedClipIDs"

    static var playAutomatically: Bool {
        UserDefaults.standard.object(forKey: playAutomaticallyKey) as? Bool ?? true
    }

    // When the setting last changed, on whichever device changed it, so the
    // watch and phone keep the newer of their two values.
    static var playAutomaticallyChangedAt: Double {
        UserDefaults.standard.double(forKey: playAutomaticallyChangedAtKey)
    }

    static func setPlayAutomatically(_ isOn: Bool, changedAt: Double) {
        UserDefaults.standard.set(isOn, forKey: playAutomaticallyKey)
        UserDefaults.standard.set(changedAt, forKey: playAutomaticallyChangedAtKey)
    }

    // Registered by both apps: the watch shows the phone app's actions on a
    // notification the phone passes to it.
    static func registerCategory() {
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(
                identifier: category,
                actions: [UNNotificationAction(identifier: replyAction, title: "Reply", options: [.foreground])],
                intentIdentifiers: []
            )
        ])
    }

    static func clipID(in content: UNNotificationContent) -> String? {
        id("clip_id", in: content)
    }

    static func replyRecipient(in content: UNNotificationContent) -> Recipient? {
        guard clipID(in: content) != nil else { return nil }
        let info = content.userInfo
        if let groupID = info["group_id"] as? String {
            return (info["group_name"] as? String).map { .group(id: groupID, name: $0) }
        }
        guard let senderID = info["sender_id"] as? String,
              let senderName = info["sender_name"] as? String else { return nil }
        return .person(id: senderID, name: senderName)
    }

    // The sent clip a reaction notification is about.
    static func reactedClipID(in content: UNNotificationContent) -> String? {
        id("reacted_clip_id", in: content)
    }

    private static func id(_ key: String, in content: UNNotificationContent) -> String? {
        guard let id = content.userInfo[key] as? String,
              content.userInfo["server_id"] as? String == AccountStore.load()?.serverID else {
            return nil
        }
        return id
    }

    // Takes down the alerts of clips no longer unplayed, whether played or
    // deleted on this device or another of the person's.
    static func withdrawSettled(_ clips: ClipList) async {
        let unplayed = Set(clips.received.filter { $0.playedAt == nil }.map(\.id))
        let center = UNUserNotificationCenter.current()
        let settled = await center.deliveredNotifications().filter { notification in
            clipID(in: notification.request.content).map { !unplayed.contains($0) } ?? false
        }
        center.removeDeliveredNotifications(withIdentifiers: settled.map(\.request.identifier))
    }

    // True the first time it is called for a clip, so a notification reopened
    // from Notification Center does not play again on its own.
    static func claimAutoplay(of clipID: String) -> Bool {
        let defaults = UserDefaults.standard
        var played = defaults.stringArray(forKey: autoplayedKey) ?? []
        guard !played.contains(clipID) else { return false }
        played.append(clipID)
        defaults.set(Array(played.suffix(200)), forKey: autoplayedKey)
        return true
    }
}
