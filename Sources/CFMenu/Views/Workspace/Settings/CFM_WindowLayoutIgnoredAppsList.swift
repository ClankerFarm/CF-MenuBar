// SPDX-License-Identifier: PolyForm-Strict-1.0.0
// Copyright (c) 2026 ClankerFarm

import SwiftUI

struct WindowLayoutIgnoredAppsList: View {
    @ObservedObject private var l10n = L10n.shared
    @ObservedObject private var ignored = WindowLayoutIgnoredApps.shared

    private var text: WindowLayoutIgnoredAppsStrings {
        FeatureStrings.windowLayoutIgnoredApps(l10n.language)
    }

    var body: some View {
        AppBundleList(title: text.listTitle,
                      caption: text.caption,
                      addTitle: text.addButton,
                      removeLabel: text.removeButton,
                      bundleIDs: ignored.apps,
                      reachesEveryApp: true,
                      acceptsExecutables: true,
                      onAdd: {
                          ignored.add($0)
                          WindowLayoutService.shared.syncWithPreferences()
                      },
                      onRemove: {
                          ignored.remove($0)
                          WindowLayoutService.shared.syncWithPreferences()
                      })
    }
}
