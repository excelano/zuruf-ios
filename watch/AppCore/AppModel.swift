// AppModel.swift
// AppCore
// Author: David M. Anderson
// Built with AI assistance (Claude, Anthropic)

import Foundation
import UserNotifications
import WidgetKit
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    #if DEBUG
    static let apnsEnvironment = "sandbox"
    #else
    static let apnsEnvironment = "production"
    #endif

    #if os(watchOS)
    static let platform = "watchos"
    #else
    static let platform = "ios"
    #endif

    @Published private(set) var account = DemoMode.isActive ? DemoMode.account : AccountStore.load()
    @Published private(set) var contacts: Contacts? = DemoMode.isActive ? DemoMode.contacts : nil
    @Published private(set) var clips: ClipList? = DemoMode.isActive ? DemoMode.clips : nil
    @Published private(set) var refreshError: String?
    @Published var talkPath: [Recipient] = DemoMode.has("--demo-talk")
        ? [.group(id: DemoMode.crew.id, name: DemoMode.crew.name)] : []
    @Published var showInbox = DemoMode.has("--demo-inbox")
    let outbox = Outbox()

    private var apnsToken: String?
    private var isRefreshing = false

    var api: ZurufAPI? {
        account.map(ZurufAPI.init)
    }

    var unplayedCount: Int {
        clips?.received.filter { $0.playedAt == nil }.count ?? 0
    }

    func join(server: String, code: String, displayName: String) async throws {
        let url = try ZurufAPI.serverURL(from: server)
        let account = try await ZurufAPI.redeem(server: url, code: code, displayName: displayName)
        try await signIn(account)
        AccountLink.shared.share(account)
    }

    // Signs in with the account the paired watch or phone passed over, as a
    // device of its own. One already signed in keeps its account.
    func adopt(_ shared: Account) async {
        guard account == nil, !DemoMode.isActive,
              let account = try? await ZurufAPI(account: shared).linkDevice() else { return }
        try? await signIn(account)
    }

    // The paired watch or phone deleted this account, so it is gone here too.
    func signedOutElsewhere(_ userID: String) {
        if account?.userID == userID {
            signOut()
        }
    }

    private func signIn(_ account: Account) async throws {
        try AccountStore.save(account)
        self.account = account
        await registerDevice()
        await refresh()
    }

    // Deletes the account on the server, then forgets it here. An account the
    // server no longer knows is already gone, so a 401 still signs out.
    func deleteAccount() async throws {
        do {
            try await api?.deleteAccount()
        } catch APIError.status(401, _) {
        }
        signOut()
    }

    private func signOut() {
        if let account {
            AccountLink.shared.shareSignOut(of: account.userID)
        }
        AccountStore.delete()
        LastRecipient.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: "Talk")
        #if os(watchOS)
        SavedRecipients.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: "TalkTo")
        WidgetCenter.shared.invalidateConfigurationRecommendations()
        #endif
        outbox.removeAll()
        Transcripts.shared.removeAll()
        account = nil
        contacts = nil
        clips = nil
    }

    func requestNotifications() async {
        guard !DemoMode.isActive else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        #if os(watchOS)
        WKApplication.shared().registerForRemoteNotifications()
        #else
        UIApplication.shared.registerForRemoteNotifications()
        #endif
    }

    func apnsTokenReceived(_ token: String) async {
        apnsToken = token
        await registerDevice()
    }

    func refresh() async {
        guard let api, !DemoMode.isActive else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            async let fetchedContacts = api.contacts()
            async let fetchedClips = api.clips()
            self.contacts = try await fetchedContacts
            self.clips = try await fetchedClips
            saveRecipients()
            refreshError = nil
        } catch APIError.status(401, _) {
            // The account was deleted, most likely on the paired device, whose
            // notice this one missed; it may have shared a new account since.
            signOut()
            await AccountLink.shared.catchUp()
        } catch {
            SendLog.shared.note("refresh", error: error)
            refreshError = error.localizedDescription
        }
    }

    func appBecameActive() {
        outbox.send()
        guard !isRefreshing else { return }
        Task { await refresh() }
    }

    // Sending to a person or group answers what they sent, so their unplayed
    // clips count as played.
    func send(_ file: URL, to recipient: Recipient) {
        outbox.enqueue(file, to: recipient)
        if let answered = clips?.received.filter({ $0.belongs(to: recipient) && $0.playedAt == nil }).map(\.id),
           !answered.isEmpty {
            Task { await markPlayed(answered) }
        }
        if LastRecipient.load() != recipient {
            LastRecipient.save(recipient)
            WidgetCenter.shared.reloadTimelines(ofKind: "Talk")
        }
    }

    // People and groups for the Talk to complication, bots left out.
    private func saveRecipients() {
        #if os(watchOS)
        guard let contacts else { return }
        let recipients = contacts.users.filter { !$0.isBot }.map { Recipient.person(id: $0.id, name: $0.displayName) }
            + contacts.groups.map { Recipient.group(id: $0.id, name: $0.name) }
        guard recipients != SavedRecipients.load() else { return }
        SavedRecipients.save(recipients)
        WidgetCenter.shared.reloadTimelines(ofKind: "TalkTo")
        WidgetCenter.shared.invalidateConfigurationRecommendations()
        #endif
    }

    func talk(to recipient: Recipient) {
        talkPath = [recipient]
    }

    // Opens the talk screen for whoever sent a clip, ready for a reply.
    func reply(toClip clipID: String, recipient: Recipient?) async {
        showInbox = false
        talkPath = recipient.map { [$0] } ?? []
        await refresh()
        if recipient == nil, let clip = clips?.received.first(where: { $0.id == clipID }) {
            talk(to: clip.replyRecipient)
        }
    }

    func markPlayed(_ clipID: String) async {
        await markPlayed([clipID])
    }

    // Clears the unplayed dots at once; the refresh restores any the server refused.
    func markPlayed(_ clipIDs: [String]) async {
        for clipID in clipIDs {
            if let index = clips?.received.firstIndex(where: { $0.id == clipID && $0.playedAt == nil }) {
                clips?.received[index].playedAt = Date()
            }
        }
        for clipID in clipIDs {
            try? await api?.markPlayed(clipID: clipID)
        }
        await refresh()
    }

    // Choosing the emoji already on a clip takes the reaction back; any other
    // replaces it. Reacting counts as playing. Shown at once; the refresh
    // restores what the server holds if it refused.
    func react(_ emoji: String, to clipID: String) async {
        guard let me = account?.userID,
              let index = clips?.received.firstIndex(where: { $0.id == clipID }),
              var clip = clips?.received[index] else { return }
        let removing = clip.reaction(of: me) == emoji
        clip.reactions.removeAll { $0.userId == me }
        if !removing {
            clip.reactions.append(Reaction(userId: me, emoji: emoji))
            clip.playedAt = clip.playedAt ?? Date()
        }
        clips?.received[index] = clip
        if removing {
            try? await api?.removeReaction(fromClip: clipID)
        } else {
            try? await api?.react(emoji, toClip: clipID)
        }
        await refresh()
    }

    func deleteClip(_ clipID: String) async {
        clips?.received.removeAll { $0.id == clipID }
        try? await api?.deleteClip(clipID: clipID)
        await refresh()
    }

    // Opens the conversation a clip you sent belongs to.
    func openConversation(ofSentClip clipID: String) async {
        await refresh()
        if let recipient = clips?.sent.first(where: { $0.id == clipID }).flatMap(recipient(of:)) {
            talk(to: recipient)
        }
    }

    func recipient(of clip: SentClip) -> Recipient? {
        if let toGroup = clip.toGroup {
            return contacts?.name(ofGroup: toGroup).map { .group(id: toGroup, name: $0) }
        }
        return clip.toUser.flatMap { id in contacts?.name(ofUser: id).map { .person(id: id, name: $0) } }
    }

    func recipientName(of clip: SentClip) -> String {
        recipient(of: clip)?.name ?? (clip.toGroup == nil ? "Someone" : "Group")
    }

    private func registerDevice() async {
        guard let api, let apnsToken else { return }
        try? await api.registerDevice(apnsToken: apnsToken, environment: Self.apnsEnvironment, platform: Self.platform)
    }
}
