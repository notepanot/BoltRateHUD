import Foundation

/// Shared App Group storage & Darwin notification bridge between
/// the ReplayKit Broadcast Extension and the main PiP HUD app.
public enum AppGroupStore {
    public static let appGroupID = "group.com.panot.boltratehud"
    public static let broadcastExtensionBundleID = "com.panot.boltratehud.BroadcastExtension"
    public static let offerUpdatedNotification = "com.panot.boltratehud.offerUpdated" as CFString

    private static let latestOfferKey = "latest_offer_snapshot"
    private static let thresholdsKey = "rate_thresholds"
    private static let broadcastActiveKey = "broadcast_active"

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    public static func saveLatestOffer(_ offer: BoltOfferSnapshot) {
        guard let defaults, let data = try? JSONEncoder().encode(offer) else { return }
        defaults.set(data, forKey: latestOfferKey)
        postOfferUpdatedNotification()
    }

    public static func loadLatestOffer() -> BoltOfferSnapshot? {
        guard let defaults,
              let data = defaults.data(forKey: latestOfferKey),
              let offer = try? JSONDecoder().decode(BoltOfferSnapshot.self, from: data) else {
            return nil
        }
        return offer
    }

    public static func clearLatestOffer() {
        defaults?.removeObject(forKey: latestOfferKey)
        postOfferUpdatedNotification()
    }

    public static func saveThresholds(_ thresholds: RateThresholds) {
        guard let defaults, let data = try? JSONEncoder().encode(thresholds) else { return }
        defaults.set(data, forKey: thresholdsKey)
        postOfferUpdatedNotification()
    }

    public static func loadThresholds() -> RateThresholds {
        guard let defaults,
              let data = defaults.data(forKey: thresholdsKey),
              let thresholds = try? JSONDecoder().decode(RateThresholds.self, from: data) else {
            return RateThresholds()
        }
        return thresholds
    }

    public static func setBroadcastActive(_ isActive: Bool) {
        defaults?.set(isActive, forKey: broadcastActiveKey)
        postOfferUpdatedNotification()
    }

    public static func isBroadcastActive() -> Bool {
        defaults?.bool(forKey: broadcastActiveKey) ?? false
    }

    public static func postOfferUpdatedNotification() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName(offerUpdatedNotification), nil, nil, true)
    }
}
