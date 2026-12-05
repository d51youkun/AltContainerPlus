//
//  ACPGuestNotificationSupport.swift
//  LiveContainer
//
//  StickContainer (rebuild): host-side support for guest local
//  notifications. A guest schedules notifications through its
//  own UNUserNotificationCenter, which TweakLoader redirects to
//  the host's identity (fixLocalNotification, on by default), so
//  the pending requests belong to this app and are delivered by
//  the system even when no guest is running. Two things are
//  needed on the host side for those to actually reach the user:
//
//   - notification authorization held by the host itself (the
//     requests are the host's as far as the system is concerned);
//   - a notification-center delegate that presents banners
//     while the host UI is in the foreground (without one, iOS
//     quietly files foreground notifications away with no
//     banner).
//
//  Installed from LCAppListView.onAppear (patch 0004). A guest
//  running in classic mode may set its own delegate, which then
//  governs while that guest is in front; returning to the app
//  list reinstalls this one.
//

import Foundation
import UserNotifications

final class ACPGuestNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ACPGuestNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound, .badge]
    }
}

enum ACPGuestNotificationSupport {
    static func install() {
        let center = UNUserNotificationCenter.current()
        if !(center.delegate is ACPGuestNotificationDelegate) {
            center.delegate = ACPGuestNotificationDelegate.shared
        }
        // No prompt when the status is already determined.
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }
}
