#!/bin/sh
# Fails if text in GradaPresentation is looked up without `bundle: .module`. Such a lookup searches the app's catalog
# instead of the package's, and a miss shows English without any error.
# Each `String(localized:` needs `bundle: .module` on its own line. The other localized types default to the main
# bundle even when made from a plain literal, so they aren't allowed at all.
cd "$(dirname "$0")/../.." || exit 1
find Packages/GradaKit/Sources/GradaPresentation -name '*.swift' -exec awk '
    {
        text = $0
        lookups = gsub(/String(\.init)?\(localized:/, "", text)
        bundles = gsub(/bundle: \.module/, "", text)
        if (lookups != bundles || text ~ /LocalizedStringResource|LocalizedStringKey|NSLocalizedString|\(localized:|localizedString\(/) {
            print FILENAME ":" FNR ": " $0
            missing = 1
        }
    }
    END { exit missing }' {} +
