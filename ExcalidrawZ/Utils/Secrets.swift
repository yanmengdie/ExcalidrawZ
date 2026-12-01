//
//  Secrets.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 3/14/25.
//

import Foundation

struct Secrets {
    static let shared = Secrets()

    // The collaboration editor needs the ExcalidrawZ JavaScript bridge.
    let collabURL = URL(string: "https://app-collab.excalidrawz.chocoford.com")!
    let oneDriveClientID: String? = nil
    let googleDriveClientID: String? = nil
}
