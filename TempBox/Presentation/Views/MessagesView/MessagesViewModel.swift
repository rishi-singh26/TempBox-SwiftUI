//
//  MessagesViewModel.swift
//  TempBox
//
//  Created by Rishi Singh on 25/09/23.
//

import Foundation
import Observation

@Observable
class MessagesViewModel {
    var showingErrorAlert = false
    var errorAlertMessage = ""

    var searchText = ""
    /// `searchText` after the list's typing delay: what the list actually shows. The detail
    /// view's previous/next buttons use it too, so they walk the list the user sees.
    var debouncedSearchText = ""

    var showDeleteMessageAlert = false
    var selectedMessForDeletion: Message?
}
