//
//  NeanderApp.swift
//  Neander
//
//  Created by Kauhe Serpa do val on 13/04/26.
//

import SwiftUI

@main
struct NeanderSimulatorAppApp: App {
    @StateObject private var vm = NeanderViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
