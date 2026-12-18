//
//  ValeApp.swift
//  Vale
//
//  Created by Lewis Johnson on 15/12/2026.
//

import SwiftUI

@main
struct ValeApp: App {
    @UIApplicationDelegateAdaptor(BackgroundEvents.self) var delegate
    var body: some Scene {
        WindowGroup {
            ContentView()
                .modifier(ValeOpening())
        }
    }
}
