# Developing GitGate

Git invokes the same executable with `--credential-helper` for HTTPS requests. The helper exits before the desktop app starts [Sparkle](https://sparkle-project.org/), the only external dependency. Local builds omit the update feed.

| Directory | Responsibility |
| --- | --- |
| [App](../Sources/GitGate/App) | Entry point, shared state, models and reminders |
| [Git](../Sources/GitGate/Git) | Credential protocol, Git configuration and repository inspection |
| [Security](../Sources/GitGate/Security) | Keychain, import and optional account lookups |
| [UI](../Sources/GitGate/UI) | SwiftUI views and the Git authentication window |
| [Tests](../Tests/GitGateTests) | Git integration, access rules, Keychain fixtures and preview rendering |
| [Resources](../Resources) and [scripts](../scripts) | App metadata, icon generation, packaging and signing |

## Build and test

Run these commands from the repository root on macOS with Swift 6 and the macOS SDK.

```sh
make build
swift test
open dist/GitGate.app
```

For the complete local suite, run the following in a logged-in macOS session. Git tests use temporary homes. Keychain tests create disposable entries. SwiftUI previews use a temporary Git home with fictional accounts. The README screenshots come from `dist/Previews/{Access,Identities,Import}.png`.

```sh
GITGATE_KEYCHAIN_TEST=1 GITGATE_PREVIEWS=1 swift test --no-parallel
```

## Signing and Touch ID

`make build` writes an ad hoc app to `dist/GitGate.app`. Export `GITGATE_SIGNING_IDENTITY` for a signed build in `dist/development/`. Also export `GITGATE_PROFILE` and `GITGATE_ENTITLEMENTS` for a provisioned build in `dist/provisioned/`. The bundle ID comes from the application identifier in your entitlements.

On a Mac with Touch ID, **Settings → Test Touch ID** exercises a temporary protected Keychain item. **Touch ID for new tokens** changes the default. Replace an existing token with **Require Touch ID** enabled to protect it.

## Releases

Install [uv](https://docs.astral.sh/uv/) and set up a Developer ID Application signing identity and a `notarytool` profile in Keychain. Use a matching provisioning profile and entitlements for your Apple team and app.

Export these variables or put the assignments in `.env.release` at the repository root. Only `make release` loads this local Bash file. Keep private keys and passwords in Keychain.

```sh
GITGATE_SIGNING_IDENTITY="Developer ID Application: Example (ABCD123456)"
GITGATE_PROFILE="$HOME/signing/app.provisionprofile"
GITGATE_ENTITLEMENTS="$HOME/signing/app.entitlements"
GITGATE_NOTARY_PROFILE="my-notary-profile"
```

For a separate distribution, run `swift package resolve` and then `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account GitGate` once. Keep the private key in Keychain. In [Info.plist](../Resources/Info.plist), set `SUPublicEDKey` to the public key and `SUFeedURL` to your own GitHub repository’s `releases/latest/download/appcast.xml` URL.

1. Increment both version fields in Info.plist, update the [in-app release notes](release-notes.md) and README links, then run the tests.
2. On Apple silicon, run `make release`. It signs the app, builds the [installer layout](../scripts/installer) with `uvx dmgbuild`, signs and notarizes the DMG, staples the ticket and checks Gatekeeper. It then signs and verifies the Sparkle feed and DMG.
3. Attach the versioned DMG, its `.sha256` file and `appcast.xml` from `dist/` to the matching GitHub release. Publish all three together as **Latest**. Editing the signed feed breaks verification.

To test an upgrade, open a separate copy of an earlier Sparkle-enabled release, select **Check for Updates…**, install and verify the new version after relaunch.

The menu bar, app and disk image share the [same mark](../Sources/GitGate/UI/GateMark.swift). After changing it, run `make build` and copy `.build/GitGate.iconset/icon_256x256.png` to `docs/gitgate.png` for the README.

## Troubleshooting

- **Git never prompts.** Check that the remote uses HTTPS, that the app is still at its original path and that the client uses the system Git configuration. Noninteractive jobs cannot open the editor or retrieve Touch ID protected tokens.
- **Wrong author.** In the checkout, run `git config --show-origin --get user.email`. A local override can take priority over a group profile.
- **App already removed.** Remove only GitGate’s include with the command below. Local metadata and generated rules remain in `~/Library/Application Support/GitGate/`.

```sh
git config --global --fixed-value --unset-all include.path "$HOME/Library/Application Support/GitGate/gitconfig"
```
