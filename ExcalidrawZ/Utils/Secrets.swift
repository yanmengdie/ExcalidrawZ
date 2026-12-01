//
//  Secrets.swift
//  ExcalidrawZ
//
//  Created by Dove Zachary on 3/14/25.
//

import Foundation

struct Secrets {
    static let shared = Secrets()

    let collabURL = URL(string: "https://excalidraw.com")!
    let oneDriveClientID: String? = nil
    let googleDriveClientID: String? = nil
}
