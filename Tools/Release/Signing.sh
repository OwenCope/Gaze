#!/bin/bash

gaze_signing_identity() {
	local mode="$1" requested="$2" identities="$3" selected
	selected="$(printf '%s\n' "$identities" | awk -v mode="$mode" -v requested="$requested" '
		$1 ~ /^[0-9]+\)$/ && length($2) == 40 && $2 !~ /[^[:xdigit:]]/ {
			name = $0
			sub(/^[^"]*"/, "", name)
			sub(/".*$/, "", name)
			eligible = name ~ /^Developer ID Application: / || (mode != "1" && name ~ /^Apple Development: /)
			if (eligible && (requested == "" || requested == $2 || requested == name)) {
				print $2
				exit
			}
		}')"
	if [ -z "$selected" ]; then
		if [ "$mode" = "1" ]; then
			echo "Release signing requires a valid Developer ID Application identity. Ad-hoc and Apple Development signatures are not accepted." >&2
			echo "Local builds can continue with an Apple Development identity. For public release, use Apple Developer Program membership to create a Developer ID Application certificate (Xcode > Settings > Accounts > Manage Certificates, or developer.apple.com), install it in the login keychain, then rerun with DIST=1 GAZE_SIGNING_IDENTITY=\"Developer ID Application: <Name> (<Team ID>)\". List installed identities with: security find-identity -v -p codesigning. Notarization and stapling are still required before Tools/Release/verify.sh passes." >&2
		else
			echo "Local builds require a valid stable Apple Development or Developer ID Application identity; the existing app was not replaced." >&2
		fi
		return 1
	fi
	printf '%s\n' "$selected"
}

gaze_verify_upgrade_identity() {
	local installed="$1" candidate="$2" current_info candidate_info requirement current_hash candidate_hash current_team candidate_team
	local apple_requirement='anchor apple generic and (certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists or certificate 1[field.1.2.840.113635.100.6.2.1] exists and certificate leaf[field.1.2.840.113635.100.6.1.12] exists)'
	current_info="$(codesign -dv --verbose=4 "$installed" 2>&1)" || return 1
	candidate_info="$(codesign -dv --verbose=4 "$candidate" 2>&1)" || return 1
	requirement="$(codesign -d -r- "$installed" 2>&1 | sed -n 's/^designated => //p')" || return 1
	if [ -z "$requirement" ] || ! codesign --verify --strict -R "=$requirement" "$candidate"; then
		echo 'Signing requirement changed. The existing app was not replaced.' >&2
		return 1
	fi
	current_hash="$(printf '%s\n' "$current_info" | sed -n 's/^CDHash=//p')"
	candidate_hash="$(printf '%s\n' "$candidate_info" | sed -n 's/^CDHash=//p')"
	[ -n "$current_hash" ] && [ -n "$candidate_hash" ] || return 1
	[ "$current_hash" != "$candidate_hash" ] || return 0
	current_team="$(printf '%s\n' "$current_info" | sed -n 's/^TeamIdentifier=//p')"
	candidate_team="$(printf '%s\n' "$candidate_info" | sed -n 's/^TeamIdentifier=//p')"
	if [ -z "$current_team" ] || [ "$current_team" = 'not set' ] || [ "$current_team" != "$candidate_team" ] ||
		! codesign --verify --strict -R "=$apple_requirement" "$installed" ||
		! codesign --verify --strict -R "=$apple_requirement" "$candidate"; then
		echo 'This update cannot reuse Gaze’s Keychain authorization. A changed self-signed build hash or signing team requires approval again. The existing app was not replaced.' >&2
		return 1
	fi
}
