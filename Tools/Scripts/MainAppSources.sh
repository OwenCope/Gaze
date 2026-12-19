#!/bin/bash

collect_gaze_main_sources() {
	local root="$1"
	local source
	GAZE_MAIN_SOURCES=()
	for source in "$root"/Sources/*/*.swift; do
		case "$source" in
			# Built as programs of their own: the Finder extension, the browser's messenger
			# and the system AutoFill extension. Never part of Gaze's own binary.
			"$root"/Sources/FinderExtension/*|"$root"/Sources/AutofillHost/*|"$root"/Sources/CredentialProvider/*) continue ;;
		esac
		GAZE_MAIN_SOURCES+=("$source")
	done
	# Vendored TourKit onboarding source (see ThirdParty/TourKit/SOURCE.json).
	# Compiled into the Gaze module directly; there is no separate TourKit module.
	GAZE_MAIN_SOURCES+=("$root/ThirdParty/TourKit/TourKit.swift")
}
