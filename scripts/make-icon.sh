#!/bin/zsh
# Draws the app icon from Packages/DesignSystem/Sources/DesignSystem/BrandMark.swift into the asset catalogue.
cd "${0:A:h:h}" || exit 1
set -e
out=App/Assets.xcassets/AppIcon.appiconset
mkdir -p $out
tool=$(mktemp -d)
swiftc -o $tool/icon scripts/icon/main.swift Packages/DesignSystem/Sources/DesignSystem/BrandMark.swift
$tool/icon $out
print '{ "info" : { "author" : "xcode", "version" : 1 } }' > App/Assets.xcassets/Contents.json
rm -r $tool
echo "icon written to $out"
